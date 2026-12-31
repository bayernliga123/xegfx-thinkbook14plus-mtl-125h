use super::*;

const MAX_MEMCPY_LEAVES: usize = 256;

impl Emitter {
    pub(in crate::native) fn memcpy_array_layout(ty: &LlType) -> Option<(&LlType, u32, u32)> {
        let LlType::Array(elem, count) = ty else { return None };
        let (scalar, lanes) = match elem.as_ref() {
            LlType::Vector(scalar, lanes) if *lanes > 0 => (scalar.as_ref(), *lanes),
            scalar => (scalar, 1),
        };
        matches!(scalar, LlType::Int(8 | 16 | 32 | 64) | LlType::Half | LlType::BFloat | LlType::Float)
            .then_some((elem.as_ref(), *count, lanes))
    }

    /// The SSA value of such a pointer is a zero placeholder. Only its raw offsets or provenance name real memory,
    /// so a load or store through the value itself would silently copy the wrong bytes.
    fn is_placeholder_pointer(&self, value: &LlValue) -> bool {
        matches!(value, LlValue::Local(name) | LlValue::Global(name) if self.unmodeled_pointers.contains(name))
    }

    // An address starts a new offset calculation. Even offset zero says nothing about its low bits.
    fn memop_alignment(&self, raw: &RawBufferOffset, align: Option<u64>) -> u64 {
        if raw.device_addr_base.is_some() {
            align.unwrap_or(1)
        } else if self.raw_byte_array_root_len(raw).is_none() && self.raw_pointer_word_aligned(raw) {
            4
        } else {
            1
        }
    }

    fn memop_width(align: u64, len: u64) -> u64 {
        if align >= 4 && len.is_multiple_of(4) {
            4
        } else if align >= 2 && len.is_multiple_of(2) {
            2
        } else {
            1
        }
    }

    fn memop_at(raw: &RawBufferOffset, byte: u64) -> Result<RawBufferOffset, String> {
        let mut at = raw.clone();
        at.const_off = raw.const_off.checked_add_unsigned(byte)
            .ok_or("native emitter: memory intrinsic offset overflow")?;
        Ok(at)
    }

    // An array member can end before the next member or the end of the record.
    fn local_padding_len(&self, gep: &LlGep, allocas: &HashMap<String, LlType>) -> Option<u64> {
        let (LlType::Ptr(0), LlValue::Local(base)) = (&gep.base.ty, &gep.base.value) else { return None };
        if gep.indices.len() < 3 || const_index(gep.indices.last()).is_none() {
            return None;
        }
        let source = self.resolve_type(allocas.get(base)?).ok()?;
        if const_index(gep.indices.first()) != Some(0) || source != self.resolve_type(&gep.source_ty).ok()? {
            return None;
        }
        let (fields, field, index) = match (&source, gep.indices.as_slice()) {
            (LlType::Struct(fields), [_, field, index]) => (fields, field, index),
            (LlType::Array(elem, count), [_, row, field, index])
                if *count > 0 && (matches!(row.value, LlValue::Local(_)) || const_index(Some(row))? < *count) =>
            {
                let LlType::Struct(fields) = elem.as_ref() else { return None };
                (fields, field, index)
            }
            _ => return None,
        };
        let member = const_index(Some(field))? as usize;
        let LlType::Array(elem, count) = fields.get(member)? else { return None };
        let step = const_index(Some(index))?;
        if step < *count {
            return None;
        }
        let (offsets, size, _) = crate::layout::struct_layout_in(fields, false, &self.ir.types, self.air_data_layout.as_ref(), 0)?;
        let (width, align) = self.raw_type_size_align(elem).ok()?;
        let start = offsets[member].checked_add(u64::from(step).checked_mul(round_up_u64(width, align))?)?;
        offsets.get(member + 1).copied().unwrap_or(size).checked_sub(start).filter(|&n| n > 0)
    }

    pub(in crate::native::emitter) fn prepare_local_padding(
        &mut self, f: &LlFunction, blocks: &mut [crate::native::cfg::BodyBlock],
    ) -> Result<(), String> {
        self.local_padding.clear();
        let allocas = self.ir.local_allocas(f);
        if allocas.is_empty() {
            return Ok(());
        }
        let mut slots = HashMap::default();
        for (name, ty) in &allocas {
            if let LlType::Array(elem, n) = ty {
                if **elem == LlType::Int(8) {
                    slots.insert(name.as_str(), (name.as_str(), u64::from(*n)));
                }
            }
        }
        for inst in f.carrier_insts() {
            let (Some(name), Some(gep)) = (inst.result.as_deref(), inst.gep().as_deref()) else { continue };
            if let Some(len) = self.local_padding_len(gep, &allocas) {
                self.local_padding.insert(name.to_string(), len);
            } else if let LlValue::Local(base) = &gep.base.value {
                if let Some(slot) = slots.get(base.as_str()).copied().filter(|_| gep.indices.iter().all(typed_value_is_zero)) {
                    slots.insert(name, slot);
                }
            }
        }
        if self.local_padding.is_empty() {
            return Ok(());
        }
        // Follow copies through temporary byte arrays, including a save from one slot to another.
        let mut scalars = HashSet::<String>::default();
        loop {
            let before = self.local_padding.len() + scalars.len();
            for inst in f.carrier_insts() {
                if !inst.uses_any(|n| self.local_padding.contains_key(n) || scalars.contains(n)) {
                    continue;
                }
                if let Some(call) = inst.call().as_deref() {
                    if call.callee.starts_with("llvm.lifetime.") {
                        continue;
                    }
                    if (call.callee.starts_with("llvm.memcpy.p0.p0.") || call.callee.starts_with("llvm.memmove.p0.p0."))
                        && !inst.uses_any(|n| scalars.contains(n))
                    {
                        for arg in call.args.iter().take(2) {
                            let LlValue::Local(name) = &arg.value else { continue };
                            if let Some(&(root, len)) = slots.get(name.as_str()) {
                                for (&alias, &(base, _)) in &slots {
                                    if base == root {
                                        self.local_padding.insert(alias.to_string(), len);
                                    }
                                }
                            }
                        }
                        continue;
                    }
                }
                if let Some(name) = &inst.result {
                    if inst.gep().is_some() && slots.contains_key(name.as_str()) {
                        continue;
                    }
                    if inst.phi_values().is_some() && inst.uses_any(|n| scalars.contains(n)) {
                        scalars.insert(name.clone());
                        continue;
                    }
                }
                // A split tail can also travel as a scalar, possibly through a loop phi.
                let fits = |ptr: &TypedValue, ty: &LlType| {
                    let LlValue::Local(name) = &ptr.value else { return false };
                    matches!(ty, LlType::Int(8 | 16 | 32 | 64) | LlType::Half | LlType::Float)
                        && !slots.contains_key(name.as_str()) && self.local_padding.get(name).is_some_and(|&n|
                        self.raw_type_size_align(ty).is_ok_and(|(size, _)| size <= n))
                };
                if let (Some(load), Some(name)) = (inst.load().as_deref(), &inst.result) {
                    if fits(&load.ptr, &load.result_ty) {
                        scalars.insert(name.clone());
                        continue;
                    }
                }
                if inst.store().as_deref().is_some_and(|(v, p)| fits(p, &v.ty)) {
                    continue;
                }
                return Err("native emitter: observable use of local padding".into());
            }
            if before == self.local_padding.len() + scalars.len() {
                break;
            }
        }
        for block in blocks {
            let Some(typed) = block.typed_mut() else { continue };
            if crate::native::cfg::structured_emit::terminator_uses(typed).iter()
                .any(|n| self.local_padding.contains_key(n) || scalars.contains(n))
            {
                return Err("native emitter: local padding escapes through terminator".into());
            }
            typed.insts.retain(|inst| {
                !inst.result.as_ref().is_some_and(|n| scalars.contains(n))
                    && !inst.store().as_deref().is_some_and(|(_, p)|
                        matches!(&p.value, LlValue::Local(n) if self.local_padding.contains_key(n)))
            });
        }
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_raw_copy(
        &mut self,
        call: &LlCall,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let device_move = call.callee.starts_with("llvm.memmove.p1.p1.");
        let local_move = call.callee.starts_with("llvm.memmove.p0.p0.") && !self.local_padding.is_empty();
        if !device_move && !local_move && !call.callee.starts_with("llvm.memcpy.") {
            return Ok(false);
        }
        let [_, _, length, volatile] = call.args.as_slice() else { return Ok(false) };
        let Some(len) = typed_value_u64(length).filter(|_| matches!(volatile.value, LlValue::Bool(false))) else {
            return Err(format!("native emitter: {} needs a constant length and nonvolatile access", call.callee));
        };
        if len == 0 {
            return Ok(false);
        }
        fn copy_name(arg: &TypedValue) -> Option<&str> {
            match &arg.value {
                LlValue::Local(name) => Some(name),
                // A threadgroup variable or a constant program table.
                LlValue::Global(name) if matches!(arg.ty, LlType::Ptr(2 | 3)) => Some(name),
                _ => None,
            }
        }
        let (Some(dst_name), Some(src_name)) = (copy_name(&call.args[0]), copy_name(&call.args[1])) else {
            return Ok(false);
        };
        if self.local_padding.contains_key(dst_name) || self.local_padding.contains_key(src_name) {
            if [dst_name, src_name].iter().all(|&name| self.local_padding.get(name).is_some_and(|&n| len <= n)) {
                return Ok(true);
            }
            return Err("native emitter: local copy crosses padding or exposes it as data".into());
        }
        if local_move {
            return Ok(false);
        }
        let dst_raw = self.raw_offsets.get(dst_name).cloned();
        let src_raw = self.raw_offsets.get(src_name).cloned();
        if device_move && !matches!((&dst_raw, &src_raw), (Some(d), Some(s)) if d.addrspace == 1 && s.addrspace == 1) {
            return Ok(false);
        }
        for raw in dst_raw.iter().chain(&src_raw) {
            if raw.unmodelable || (raw.device_addr_base.is_none() && raw.dyn_terms.is_empty()
                && (raw.const_off < 0 || (raw.const_off as u64).checked_add(len).is_none_or(|end| end > 1 << 32)))
            {
                return Err(format!("native emitter: unproven buffer offset: {}", call.callee));
            }
            if matches!(raw.addrspace, 0 | 3)
                && self.raw_byte_array_root_len(raw).is_some_and(|size| !self.byte_range_fits(raw, len, size))
            {
                return Err(format!("native emitter: unproven local memcpy range: {}", call.callee));
            }
        }
        if let Some(src) = src_raw.as_ref().filter(|src| src.addrspace == 1 && call.args[0].ty == LlType::Ptr(0)) {
            let fixed_source = src.dyn_terms.is_empty() && src.device_addr_base.is_none();
            if let Some(dst) = dst_raw.as_ref().filter(|d| self.raw_byte_array_root_len(d).is_some()) {
                // The byte view must not hide a partial element from the dynamic-source guard.
                let declared = self.values.get(&dst.root)
                    .and_then(|(id, _)| self.local_array_elements.get(id));
                if let Some((_, elem)) = declared.filter(|_| !fixed_source) {
                    let (size, align) = self.raw_type_size_align(elem)?;
                    if !len.is_multiple_of(round_up_u64(size, align)) {
                        return Err(format!("unresolved external shader function: {}", call.callee));
                    }
                }
            }
            if let Some((root, LlType::Array(elem, _), range)) =
                self.local_memcpy_array(dst_name, len, &call.callee, fixed_source)?
            {
                if src.device_addr_base.is_none() {
                    self.emit_raw_to_local_array(src, root, &elem, range, instructions)?;
                    return Ok(true);
                }
            }
        }
        if let (Some(dst), Some(src)) = (dst_raw.as_ref(), src_raw.as_ref()) {
            let align = self.memop_alignment(dst, call.arg_aligns[0])
                .min(self.memop_alignment(src, call.arg_aligns[1]));
            let step = if dst.device_addr_base.is_some() || src.device_addr_base.is_some() {
                Self::memop_width(align, len)
            } else if align >= 4 && len.is_multiple_of(4) {
                4
            } else {
                1
            };
            let ty = LlType::Int(step as u32 * 8);
            if device_move && len / step > MAX_MEMCPY_LEAVES as u64 {
                return Ok(false);
            }
            // Even distinct device parameters can alias. Snapshot before the first write.
            let mut values = Vec::new();
            for byte in (0..len).step_by(step as usize) {
                let value = if src.device_addr_base.is_some() {
                    let value = self.fresh();
                    self.emit_device_addr_load(value, &ty, &Self::memop_at(src, byte)?, None, instructions)?;
                    value
                } else if step == 4 {
                    self.emit_raw_word_load(src, byte, instructions)?
                } else {
                    let value = self.fresh();
                    self.emit_raw_scalar_load(value, &ty, src, byte, None, instructions)?;
                    value
                };
                values.push((byte, value));
            }
            for (byte, value) in values {
                if dst.device_addr_base.is_some() {
                    self.emit_device_addr_store(&ty, value, &Self::memop_at(dst, byte)?, instructions)?;
                } else if step == 4 {
                    self.emit_raw_word_store(dst, byte, value, instructions)?;
                } else {
                    self.emit_raw_scalar_store(&ty, value, dst, byte, None, instructions)?;
                }
            }
            return Ok(true);
        }

        if let Some(dst) = dst_raw {
            if dst.addrspace == 1 && self.emit_padding_memcpy(&call.args[1], &dst, len, instructions)? {
                return Ok(true);
            }
            let dst_align = call.arg_aligns.first().copied().flatten();
            let leave_source_padding = self.unmodeled_pointers.contains(dst_name);
            if dst.addrspace == 1 || (dst.addrspace == 0 && call.args[1].ty == LlType::Ptr(0)
                && self.raw_byte_array_root_len(&dst).is_some())
            {
                if self.emit_raw_leaf_memcpy(&call.args[1], &dst, len, true, instructions)? {
                    return Ok(true);
                }
                if call.args[1].ty == LlType::Ptr(3) {
                    return Err(format!("native emitter: unsupported threadgroup source range for {}", call.callee));
                }
            }
            if self.emit_typed_to_raw_memcpy(
                &dst,
                dst_align,
                &call.args[1],
                len,
                leave_source_padding,
                instructions,
            )? {
                return Ok(true);
            }
            if self.raw_byte_array_root_len(&dst).is_some() {
                return Err(format!("native emitter: no byte copy from typed source for {}", call.callee));
            }
            return self.emit_raw_byte_run_memcpy(
                &dst,
                &call.args[1],
                len,
                true,
                instructions,
            );
        }

        if let Some(src) = src_raw {
            if src.addrspace == 1 || (src.addrspace == 0 && call.args[0].ty == LlType::Ptr(0)
                && self.raw_byte_array_root_len(&src).is_some())
            {
                if self.emit_raw_leaf_memcpy(&call.args[0], &src, len, false, instructions)? {
                    return Ok(true);
                }
                if call.args[0].ty == LlType::Ptr(3) {
                    return Err(format!("native emitter: unsupported threadgroup destination range for {}", call.callee));
                }
            }
            if !self.raw_pointer_word_aligned(&src) {
                return Ok(false);
            }
            // Whole words only: a shorter or shifted range must not touch its neighbours.
            if let Some((dst_root, dst_addrspace, dst_base)) = self
                .byte_gep_root_and_const_offset(&call.args[0])?
                .filter(|(_, _, base)| len % 4 == 0 && base % 4 == 0)
            {
                if dst_base < 0 || dst_base as u64 > u32::MAX as u64 - len {
                    return Ok(false);
                }
                let dst_ptr_ty =
                    self.ptr_type_id(llvm_pointer_storage(dst_addrspace)?, &LlType::Int(8))?;
                for byte in (0..len).step_by(4) {
                    let word = self.emit_memcpy_word_load(&src, byte, instructions)?;
                    let dst_ptr = self.fresh();
                    let byte_offset = self.const_uint(dst_base as u32 + byte as u32)?;
                    instructions.push(Self::inst(
                        Op::InBoundsAccessChain,
                        Some(dst_ptr_ty),
                        Some(dst_ptr),
                        vec![Operand::IdRef(dst_root), Operand::IdRef(byte_offset)],
                    ));
                    instructions.push(Self::inst(
                        Op::Store,
                        None,
                        None,
                        vec![Operand::IdRef(dst_ptr), Operand::IdRef(word)],
                    ));
                }
                return Ok(true);
            }
            if self.is_placeholder_pointer(&call.args[0].value) {
                return Ok(false);
            }
            if self.emit_raw_to_typed_struct_memcpy(&call.args[0], &src, len, instructions)? {
                return Ok(true);
            }
            return self.emit_raw_byte_run_memcpy(
                &src,
                &call.args[0],
                len,
                false,
                instructions,
            );
        }
        Ok(false)
    }

    fn emit_raw_to_local_array(
        &mut self,
        src: &RawBufferOffset,
        root: Word,
        elem: &LlType,
        range: std::ops::Range<u32>,
        out: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let (size, align) = self.raw_type_size_align(elem)?;
        let stride = round_up_u64(size, align);
        let word_lanes = match elem {
            LlType::Int(8) => 4,
            LlType::Int(16) | LlType::Half | LlType::BFloat => 2,
            _ => 1,
        };
        let aligned = self.raw_pointer_word_aligned(src) && self.raw_byte_array_root_len(src).is_none();
        let mut stores = Vec::new();
        let mut index = range.start;
        while index < range.end {
            let offset = u64::from(index - range.start) * stride;
            let value = self.fresh();
            // Use the usual byte/halfword vector view for complete words in a flat array.
            let lanes = if aligned && word_lanes > 1 && range.end - index >= word_lanes {
                let word = self.emit_raw_word_load(src, offset, out)?;
                let vector = self.type_id(&LlType::Vector(Box::new(elem.clone()), word_lanes))?;
                out.push(Self::inst(Op::Bitcast, Some(vector), Some(value), vec![Operand::IdRef(word)]));
                word_lanes
            } else {
                let mut raw = src.clone();
                raw.const_off = raw.const_off.checked_add(offset as i64)
                    .ok_or("native emitter: raw buffer byte offset is out of range")?;
                self.emit_raw_load(value, elem, &raw, None, out)?;
                1
            };
            for lane in 0..lanes {
                let item = if lanes == 1 {
                    value
                } else {
                    let item = self.fresh();
                    out.push(Self::inst(
                        Op::CompositeExtract, Some(self.type_id(elem)?), Some(item),
                        vec![Operand::IdRef(value), Operand::LiteralBit32(lane)],
                    ));
                    item
                };
                let ptr = self.emit_leaf_chain(root, StorageClass::Function, &[index + lane], elem, out)?;
                stores.push(Self::inst(Op::Store, None, None, vec![Operand::IdRef(ptr), Operand::IdRef(item)]));
            }
            index += lanes;
        }
        out.extend(stores);
        Ok(())
    }

    // Typed fields and padding can be wider than the alignment of the other side of a copy.
    fn emit_memcpy_word_load(
        &mut self,
        raw: &RawBufferOffset,
        offset: u64,
        out: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        if raw.device_addr_base.is_none() {
            return self.emit_raw_word_load(raw, offset, out);
        }
        let word = self.fresh();
        self.emit_raw_scalar_load(word, &LlType::Int(32), raw, offset, None, out)?;
        Ok(word)
    }

    /// A compiler copies the padding after a member array as an element past its end. A constant table holds zeros
    /// there, and no member of it can be read to find them.
    fn emit_padding_memcpy(
        &mut self,
        src: &TypedValue,
        dst: &RawBufferOffset,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let (LlType::Ptr(2), LlValue::Local(name)) = (&src.ty, &src.value) else { return Ok(false) };
        let Some(gep) = self.gep_provenance.get(name).cloned() else { return Ok(false) };
        if self.pointer_storage_for(&src.value, 2)? != StorageClass::Private || gep.indices.len() < 3 {
            return Ok(false);
        }
        let LlType::Array(record, _) = self.resolve_type(&gep.source_ty)? else { return Ok(false) };
        let record = self.resolve_type(&record)?;
        if !typed_value_is_zero(&gep.indices[0]) || !matches!(record, LlType::Struct(_)) {
            return Ok(false);
        }
        let (mut ty, mut start, mut past) = (record.clone(), 0u64, false);
        for index in &gep.indices[2..] {
            let Some(index) = const_index_i64(index).and_then(|i| u64::try_from(i).ok()) else { return Ok(false) };
            match self.resolve_type(&ty)? {
                LlType::Struct(fields) if (index as usize) < fields.len() => {
                    let (offset, field) = self.raw_struct_member(&fields, index)?;
                    start += offset;
                    ty = field;
                }
                LlType::Array(elem, count) => {
                    let (size, align) = self.raw_type_size_align(&elem)?;
                    start = start.saturating_add(index.saturating_mul(round_up_u64(size, align)));
                    past |= index >= u64::from(count);
                    ty = *elem;
                }
                _ => return Ok(false),
            }
        }
        let size = self.raw_type_size_align(&record)?.0;
        let mut leaves = Vec::new();
        if !past
            || start > size
            || len > size - start
            || !self.collect_memcpy_leaves(&record, 0, start, start + len, &mut Vec::new(), &mut leaves)?
            || !leaves.is_empty()
        {
            return Ok(false);
        }
        let byte = LlType::Int(8);
        let zero = self.const_null(&byte)?;
        for at in 0..len {
            self.emit_raw_scalar_store(&byte, zero, dst, at, None, instructions)?;
        }
        Ok(true)
    }

    /// The leaves of one side are bytes and the other side's are wider: each wide value is stored byte by byte.
    /// From a constant table the bytes no member covers are zero; any other source must cover them all.
    fn emit_leaves_as_bytes(
        &mut self,
        dst: (Word, StorageClass, u64),
        src: (Word, StorageClass, u64),
        dst_leaves: &[(u64, Vec<u32>, LlType)],
        src_leaves: &[(u64, Vec<u32>, LlType)],
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let byte = LlType::Int(8);
        let mut bytes = HashMap::default();
        for (offset, path, leaf) in src_leaves {
            let size = self.raw_type_size_align(leaf)?.0;
            let pointer = self.emit_leaf_chain(src.0, src.1, path, leaf, instructions)?;
            let ty = self.type_id(leaf)?;
            let mut value = self.fresh();
            instructions.push(Self::inst(Op::Load, Some(ty), Some(value), vec![Operand::IdRef(pointer)]));
            let integer = LlType::Int(size as u32 * 8);
            let wide = self.type_id(&integer)?;
            if *leaf != integer {
                let cast = self.fresh();
                instructions.push(Self::inst(Op::Bitcast, Some(wide), Some(cast), vec![Operand::IdRef(value)]));
                value = cast;
            }
            for at in 0..size {
                let mut part = value;
                if at != 0 {
                    let shift = self.const_uint(at as u32 * 8)?;
                    part = self.fresh();
                    instructions.push(Self::inst(
                        Op::ShiftRightLogical, Some(wide), Some(part),
                        vec![Operand::IdRef(value), Operand::IdRef(shift)],
                    ));
                }
                if size != 1 {
                    let narrow = self.fresh();
                    let ty = self.type_id(&byte)?;
                    instructions.push(Self::inst(Op::UConvert, Some(ty), Some(narrow), vec![Operand::IdRef(part)]));
                    part = narrow;
                }
                bytes.insert(offset - src.2 + at, part);
            }
        }
        for (offset, path, leaf) in dst_leaves {
            let value = match bytes.get(&(offset - dst.2)) {
                Some(&value) => value,
                None if src.1 == StorageClass::Private => self.const_null(&byte)?,
                None => return Ok(false),
            };
            let pointer = self.emit_leaf_chain(dst.0, dst.1, path, leaf, instructions)?;
            instructions.push(Self::inst(Op::Store, None, None, vec![Operand::IdRef(pointer), Operand::IdRef(value)]));
        }
        Ok(true)
    }

    fn emit_raw_leaf_memcpy(
        &mut self,
        typed: &TypedValue,
        raw: &RawBufferOffset,
        len: u64,
        raw_is_destination: bool,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if raw.addrspace == 0 && self.is_packed_root(&raw.root) {
            return Ok(false);
        }
        // A constant table (address space 2) can only be the source.
        let readable = matches!(typed.ty, LlType::Ptr(0 | 3)) || (raw_is_destination && typed.ty == LlType::Ptr(2));
        if !readable || self.is_placeholder_pointer(&typed.value) {
            return Ok(false);
        }
        staged_emit(instructions, |out| {
            let Some((base, storage, ty, start)) = self.leaf_memcpy_side(typed, len, out)? else {
                return Ok(false);
            };
            let mut leaves = Vec::new();
            if !(matches!(storage, StorageClass::Function | StorageClass::Workgroup)
                || raw_is_destination && storage == StorageClass::Private)
                || !self.collect_memcpy_leaves(&ty, 0, start, start + len, &mut Vec::new(), &mut leaves)?
                || leaves.is_empty()
            {
                return Ok(false);
            }
            let mut fields = Vec::with_capacity(leaves.len());
            let mut covered = 0;
            for (offset, path, leaf) in leaves {
                let ptr = self.emit_leaf_chain(base, storage, &path, &leaf, out)?;
                covered += self.raw_type_size_align(&leaf)?.0;
                fields.push((offset - start, leaf, ptr));
            }

            // A byte-backed local can expose every byte again after a round trip.
            if raw.addrspace == 0 && covered != len {
                return Ok(false);
            }
            let mut shadow = Vec::new();
            if storage == StorageClass::Function && start == 0 && covered < len
                && len.is_multiple_of(4) && self.raw_byte_array_root_len(raw).is_none()
            {
                if raw_is_destination {
                    shadow = self.typed_memcpy_words_with_raw_padding(typed, len, Vec::new())?
                        .unwrap_or_default();
                } else if self.raw_pointer_word_aligned(raw)
                    && self.raw_memcpy_shadow_reaching.values().any(|site| *site == self.current_tir_inst)
                {
                    for offset in (0..len).step_by(4) {
                        shadow.push((offset, self.emit_memcpy_word_load(raw, offset, out)?));
                    }
                }
            }
            self.emit_raw_memcpy_fields(raw, raw_is_destination, &fields, &shadow, out)?;
            if !raw_is_destination && !shadow.is_empty() {
                self.raw_memcpy_shadows.insert(self.current_tir_inst, shadow);
            }
            Ok(true)
        })
    }

    fn emit_raw_memcpy_fields(
        &mut self,
        raw: &RawBufferOffset,
        raw_is_destination: bool,
        fields: &[(u64, LlType, Word)],
        shadow: &[(u64, Word)],
        out: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let aligned = self.raw_pointer_word_aligned(raw) && self.raw_byte_array_root_len(raw).is_none();
        let mut stores = Vec::new();
        let mut seed_padding = vec![raw_is_destination; shadow.len()];
        for group in fields.chunk_by(|a, b| a.0 / 4 == b.0 / 4) {
            let offset = group[0].0;
            // Offsets are relative to the copy, even for a suffix of a larger record.
            let mut next = offset;
            let full = aligned && offset.is_multiple_of(4) && group.iter().all(|(at, ty, _)| {
                let Some(width) = bitcast_width(ty) else { return false };
                if *at != next || !matches!(width, 8 | 16 | 32) {
                    return false;
                }
                next += u64::from(width / 8);
                true
            }) && next == offset + 4;

            let index = (offset / 4) as usize;
            if raw_is_destination {
                if full && !seed_padding.is_empty() {
                    seed_padding[index] = false;
                }
                let mut packed = None;
                for (at, ty, ptr) in group {
                    let value = self.fresh();
                    out.push(Self::inst(
                        Op::Load, Some(self.type_id(ty)?), Some(value), vec![Operand::IdRef(*ptr)],
                    ));
                    if !full || group.len() == 1 {
                        self.emit_raw_scalar_store(ty, value, raw, *at, None, &mut stores)?;
                        continue;
                    }
                    let size = if *ty == LlType::Int(8) { 1 } else { 2 };
                    let bits = self.emit_raw_subword_store_bits(ty, value, size, out)?;
                    packed = Some(if let Some(low) = packed {
                        let uint = self.type_id(&LlType::Int(32))?;
                        let shift = self.const_uint(((at - offset) * 8) as u32)?;
                        let high = self.fresh();
                        out.push(Self::inst(
                            Op::ShiftLeftLogical, Some(uint), Some(high),
                            vec![Operand::IdRef(bits), Operand::IdRef(shift)],
                        ));
                        let merged = self.fresh();
                        out.push(Self::inst(
                            Op::BitwiseOr, Some(uint), Some(merged),
                            vec![Operand::IdRef(low), Operand::IdRef(high)],
                        ));
                        merged
                    } else {
                        bits
                    });
                }
                if let Some(word) = packed {
                    self.emit_raw_scalar_store(&LlType::Int(32), word, raw, offset, None, &mut stores)?;
                }
            } else {
                let word = if full {
                    Some(match shadow.get(index) {
                        Some(&(_, word)) => word,
                        None => self.emit_memcpy_word_load(raw, offset, out)?,
                    })
                } else {
                    None
                };
                for (at, ty, ptr) in group {
                    let value = match word {
                        Some(word) if group.len() == 1 => self.emit_raw_word_as_typed_scalar(word, ty, out)?,
                        Some(word) => self.emit_memcpy_subword(word, ((at - offset) * 8) as u32, ty, out)?,
                        None => {
                            let value = self.fresh();
                            self.emit_raw_scalar_load(value, ty, raw, *at, None, out)?;
                            value
                        }
                    };
                    stores.push(Self::inst(
                        Op::Store, None, None, vec![Operand::IdRef(*ptr), Operand::IdRef(value)],
                    ));
                }
            }
        }
        // Seed padding only from a unique reaching copy, after all loads and before live fields.
        for (&(at, word), needed) in shadow.iter().zip(seed_padding) {
            if needed {
                self.emit_raw_scalar_store(&LlType::Int(32), word, raw, at, None, out)?;
            }
        }
        out.extend(stores);
        Ok(())
    }

    fn emit_memcpy_subword(
        &mut self,
        word: Word,
        shift: u32,
        ty: &LlType,
        out: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let mut bits = word;
        if shift != 0 {
            bits = self.fresh();
            out.push(Self::inst(
                Op::ShiftRightLogical, Some(self.type_id(&LlType::Int(32))?), Some(bits),
                vec![Operand::IdRef(word), Operand::IdRef(self.const_uint(shift)?)],
            ));
        }
        let integer = if *ty == LlType::Half { &LlType::Int(16) } else { ty };
        let narrow = self.fresh();
        out.push(Self::inst(
            Op::UConvert, Some(self.type_id(integer)?), Some(narrow), vec![Operand::IdRef(bits)],
        ));
        if *ty != LlType::Half {
            return Ok(narrow);
        }
        let half = self.fresh();
        out.push(Self::inst(
            Op::Bitcast, Some(self.type_id(ty)?), Some(half), vec![Operand::IdRef(narrow)],
        ));
        Ok(half)
    }

    fn emit_raw_byte_run_memcpy(
        &mut self,
        raw: &RawBufferOffset,
        typed: &TypedValue,
        len: u64,
        raw_is_destination: bool,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if !len.is_multiple_of(4) || !self.raw_pointer_word_aligned(raw) || self.is_placeholder_pointer(&typed.value) {
            return Ok(false);
        }
        staged_emit(instructions, |instructions| {
            let Some((element, count)) = self.gep_element_run(typed, len)? else {
                return Ok(false);
            };
            if self.resolve_type(&element)? != LlType::Int(8) || u64::from(count) != len {
                return Ok(false);
            }
            let mut fields = Vec::new();
            for index in 0..count {
                let Some(ptr) = self.emit_gep_provenance_lane_ptr(typed, &element, index, instructions)? else {
                    return Ok(false);
                };
                fields.push((u64::from(index), LlType::Int(8), ptr));
            }
            self.emit_raw_memcpy_fields(raw, raw_is_destination, &fields, &[], instructions)?;
            Ok(true)
        })
    }

    pub(in crate::native::emitter) fn emit_typed_to_raw_memcpy(
        &mut self,
        dst: &RawBufferOffset,
        dst_align: Option<u64>,
        src: &TypedValue,
        len: u64,
        leave_source_padding: bool,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if self.is_placeholder_pointer(&src.value) {
            return Ok(false);
        }
        staged_emit(instructions, |instructions| {
            let Some(src_pointee) = self.pointer_pointee_for_value(&src.value)? else {
                return Ok(false);
            };
            let src_pointee = function_storage_local_type(&self.resolve_type(&src_pointee)?);
            let (src_size, _) = self.raw_type_size_align(&src_pointee)?;
            if len > src_size {
                return Ok(false);
            }
            let src_ptr = self.value_id(&src.value, &src.ty)?;
            let src_ty = self.type_id(&src_pointee)?;
            let src_value = self.fresh();
            instructions.push(Self::inst(
                Op::Load,
                Some(src_ty),
                Some(src_value),
                vec![Operand::IdRef(src_ptr)],
            ));

            // A local byte array has no word member, and memcpy can stop inside a scalar.
            if self.emit_raw_byte_array_integer_store(
                &src_pointee, src_value, dst, 0, Some(len), instructions,
            )? {
                return Ok(true);
            }
            if self.raw_byte_array_root_len(dst).is_some() {
                return Ok(false);
            }
            let mut words = Vec::new();
            if !self.collect_typed_memcpy_words(
                src_value,
                &src_pointee,
                0,
                len,
                &mut words,
                instructions,
            )? {
                return Ok(false);
            }
            words.sort_by_key(|(offset, _)| *offset);
            if words.len() != (len / 4) as usize {
                match self.typed_memcpy_words_with_raw_padding(src, len, words.clone())? {
                    Some(words_with_padding) => words = words_with_padding,
                    None if leave_source_padding => {}
                    None => return Ok(false),
                }
            }
            let mut previous = None;
            for (offset, word) in words {
                if !offset.is_multiple_of(4)
                    || offset + 4 > len
                    || previous.is_some_and(|previous| previous >= offset)
                {
                    return Ok(false);
                }
                previous = Some(offset);
                self.emit_raw_scalar_store(&LlType::Int(32), word, dst, offset, dst_align, instructions)?;
            }
            Ok(true)
        })
    }

    fn emit_element_run_memcpy(
        &mut self,
        dst: &TypedValue,
        src: &TypedValue,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let Some((dst_element, count)) = self.gep_element_run(dst, len)? else {
            return Ok(false);
        };
        let Some((src_element, src_count)) = self.gep_element_run(src, len)? else {
            return Ok(false);
        };
        if count != src_count || !types_compatible(&dst_element, &src_element) {
            return Ok(false);
        }
        let LlType::Ptr(dst_addrspace) = self.resolve_type(&dst.ty)? else {
            return Ok(false);
        };
        let dst_storage = self.pointer_storage_for(&dst.value, dst_addrspace)?;
        let mut staged = Vec::new();
        for lane in 0..count {
            let Some(dst_ptr) =
                self.emit_gep_provenance_lane_ptr(dst, &dst_element, lane, &mut staged)?
            else {
                return Ok(false);
            };
            let Some(src_ptr) =
                self.emit_gep_provenance_lane_ptr(src, &src_element, lane, &mut staged)?
            else {
                return Ok(false);
            };
            self.emit_copy_memory(dst_ptr, src_ptr, dst_storage, &dst_element, &mut staged)?;
        }
        instructions.extend(staged);
        Ok(true)
    }

    pub(in crate::native::emitter) fn typed_memcpy_words_with_raw_padding(
        &self,
        src: &TypedValue,
        len: u64,
        words: Vec<(u64, Word)>,
    ) -> Result<Option<Vec<(u64, Word)>>, String> {
        if !len.is_multiple_of(4) {
            return Ok(None);
        }
        let LlValue::Local(_) = &src.value else {
            return Ok(None);
        };
        let Some(source_site) = self.raw_memcpy_shadow_reaching.get(&self.current_tir_inst) else {
            return Ok(None);
        };
        let Some(shadow) = self.raw_memcpy_shadows.get(source_site) else {
            return Ok(None);
        };
        let mut by_offset = HashMap::default();
        for (offset, word) in words {
            if offset % 4 != 0 || offset >= len {
                return Ok(None);
            }
            by_offset.insert(offset, word);
        }
        for (offset, word) in shadow {
            if *offset % 4 != 0 || *offset >= len {
                continue;
            }
            by_offset.entry(*offset).or_insert(*word);
        }
        let expected_words = (len / 4) as usize;
        if by_offset.len() != expected_words {
            return Ok(None);
        }
        let mut words = Vec::with_capacity(expected_words);
        for index in 0..expected_words {
            let offset = (index as u64) * 4;
            let Some(word) = by_offset.get(&offset).copied() else {
                return Ok(None);
            };
            words.push((offset, word));
        }
        Ok(Some(words))
    }

    pub(in crate::native::emitter) fn collect_typed_memcpy_words(
        &mut self,
        value: Word,
        ty: &LlType,
        base_offset: u64,
        len: u64,
        words: &mut Vec<(u64, Word)>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        staged_emit(instructions, |instructions| {
            if base_offset >= len {
                return Ok(true);
            }
            match self.resolve_type(ty)? {
                LlType::Int(32) | LlType::Float => {
                    if base_offset + 4 > len {
                        return Ok(false);
                    }
                    let word = self.typed_memcpy_word(value, ty, instructions)?;
                    words.push((base_offset, word));
                    Ok(true)
                }
                LlType::Vector(elem, lanes) => {
                    if !matches!(self.resolve_type(&elem)?, LlType::Int(32) | LlType::Float) {
                        return Ok(false);
                    }
                    for lane in 0..lanes {
                        let offset = base_offset + (lane as u64) * 4;
                        if offset >= len {
                            break;
                        }
                        if offset + 4 > len {
                            return Ok(false);
                        }
                        let elem_ty = self.resolve_type(&elem)?;
                        let elem_type = self.type_id(&elem_ty)?;
                        let elem_value = self.fresh();
                        instructions.push(Self::inst(
                            Op::CompositeExtract,
                            Some(elem_type),
                            Some(elem_value),
                            vec![Operand::IdRef(value), Operand::LiteralBit32(lane)],
                        ));
                        let word = self.typed_memcpy_word(elem_value, &elem_ty, instructions)?;
                        words.push((offset, word));
                    }
                    Ok(true)
                }
                LlType::Array(elem, count) => {
                    let elem = self.resolve_type(&elem)?;
                    let (elem_size, elem_align) = self.raw_type_size_align(&elem)?;
                    let stride = round_up_u64(elem_size, elem_align);
                    let elem_type = self.type_id(&elem)?;
                    for index in 0..count {
                        let offset = base_offset + stride * index as u64;
                        if offset >= len {
                            break;
                        }
                        let elem_value = self.fresh();
                        instructions.push(Self::inst(
                            Op::CompositeExtract,
                            Some(elem_type),
                            Some(elem_value),
                            vec![Operand::IdRef(value), Operand::LiteralBit32(index)],
                        ));
                        if !self.collect_typed_memcpy_words(
                            elem_value,
                            &elem,
                            offset,
                            len,
                            words,
                            instructions,
                        )? {
                            return Ok(false);
                        }
                    }
                    Ok(true)
                }
                ref record @ (LlType::Struct(ref fields) | LlType::PackedStruct(ref fields)) => {
                    let packed = matches!(record, LlType::PackedStruct(_));
                    for index in 0..fields.len() {
                        let (offset, field) = self.raw_struct_member_layout(fields, index as u64, packed)?;
                        let offset = base_offset + offset;
                        if offset >= len {
                            break;
                        }
                        let field_type = self.type_id(&field)?;
                        let field_value = self.fresh();
                        instructions.push(Self::inst(
                            Op::CompositeExtract,
                            Some(field_type),
                            Some(field_value),
                            vec![Operand::IdRef(value), Operand::LiteralBit32(index as u32)],
                        ));
                        if !self.collect_typed_memcpy_words(
                            field_value,
                            &field,
                            offset,
                            len,
                            words,
                            instructions,
                        )? {
                            return Ok(false);
                        }
                    }
                    Ok(true)
                }
                _ => Ok(false),
            }
        })
    }

    pub(in crate::native::emitter) fn typed_memcpy_word(
        &mut self,
        value: Word,
        ty: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        match self.resolve_type(ty)? {
            LlType::Int(32) => Ok(value),
            LlType::Float => {
                let uint_ty = self.type_id(&LlType::Int(32))?;
                let word = self.fresh();
                instructions.push(Self::inst(
                    Op::Bitcast,
                    Some(uint_ty),
                    Some(word),
                    vec![Operand::IdRef(value)],
                ));
                Ok(word)
            }
            other => Err(format!(
                "native emitter: memcpy word from typed source {other:?} is not supported"
            )),
        }
    }

    /// False when the range certainly leaves the array. A dynamic index is the program's to keep in range, as it is
    /// for every other load and store.
    fn byte_range_fits(&self, raw: &RawBufferOffset, len: u64, size: u32) -> bool {
        let size = u64::from(size);
        !raw.unmodelable && len <= size && (!raw.dyn_terms.is_empty()
            || u64::try_from(raw.const_off).is_ok_and(|start| start <= size - len))
    }

    fn local_memcpy_array(
        &self,
        name: &str,
        len: u64,
        callee: &str,
        fixed_source: bool,
    ) -> Result<Option<(Word, LlType, std::ops::Range<u32>)>, String> {
        let (root, first) = if let Some(raw) = self.raw_offsets.get(name) {
            if raw.addrspace != 0 || raw.unmodelable || !raw.dyn_terms.is_empty()
                || self.raw_byte_array_root_len(raw).is_none()
            {
                return Ok(None);
            }
            let Ok(first) = u32::try_from(raw.const_off) else { return Ok(None) };
            (raw.root.as_str(), first)
        } else if let Some(gep) = self.gep_provenance.get(name) {
            let Some((root, _)) = self.local_array_elements.get(&gep.root) else { return Ok(None) };
            let root = root.as_str();
            let Some(array @ LlType::Array(..)) = self.pointer_pointees.get(root) else { return Ok(None) };
            let index = match gep.indices.as_slice() {
                [zero, index] if typed_value_is_zero(zero) && &gep.source_ty == array => index,
                [zero] if typed_value_is_zero(zero) && &gep.source_ty == array => zero,
                [index] if matches!(array, LlType::Array(elem, _) if elem.as_ref() == &gep.source_ty) => index,
                _ => return Ok(None),
            };
            let Some(first) = const_index(Some(index)) else { return Ok(None) };
            (root, first)
        } else {
            (name, 0)
        };
        if self.pointer_storage.get(root) != Some(&StorageClass::Function) {
            return Ok(None);
        }
        let Some(array) = self.pointer_pointees.get(root) else { return Ok(None) };
        let Some((elem, count, lanes)) = Self::memcpy_array_layout(array) else { return Ok(None) };
        let (size, align) = self.raw_type_size_align(elem)?;
        let stride = round_up_u64(size, align);
        // A typed vector load/store cannot move padding between elements.
        if bitcast_width(elem).map(u64::from) != stride.checked_mul(8)
            || !len.is_multiple_of(stride)
            || len / stride > u64::from(count.saturating_sub(first))
            // Constant buffer offsets need no per-element dynamic address calculation.
            || (!fixed_source && len / stride > MAX_MEMCPY_LEAVES as u64 / u64::from(lanes))
        {
            // A raw GEP can be an unmodeled placeholder that fallback would silently drop.
            if callee.starts_with("llvm.memcpy.") {
                return Err(format!("unresolved external shader function: {callee}"));
            }
            return Ok(None);
        }
        let Some(&(id, _)) = self.values.get(root) else { return Ok(None) };
        Ok(Some((id, array.clone(), first..first + (len / stride) as u32)))
    }

    pub(in crate::native::emitter) fn emit_raw_to_typed_struct_memcpy(
        &mut self,
        dst: &TypedValue,
        src: &RawBufferOffset,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        // Optimized code can name a record in a variable by the address of its first leaf, `gep %v, 0, i, 0`:
        // the trailing zeros are dropped, and the copy starts at the variable with the indices that are left.
        let mut dst = dst.clone();
        let mut path = Vec::new();
        let mut record = None;
        if let LlValue::Local(name) = &dst.value {
            if let Some(gep) = self.forward_geps.get(name).cloned() {
                let mut indices = gep.indices.as_slice();
                while indices.len() > 1 && const_index(indices.last()) == Some(0) {
                    indices = &indices[..indices.len() - 1];
                    let mut ty = self.resolve_type(&gep.source_ty)?;
                    for index in &indices[1..] {
                        let next = match ty {
                            LlType::Struct(ref fields) | LlType::PackedStruct(ref fields) => {
                                const_index(Some(index)).and_then(|i| fields.get(i as usize).cloned())
                            }
                            LlType::Array(ref elem, _) => Some((**elem).clone()),
                            _ => None,
                        };
                        let Some(next) = next else { return Ok(false) };
                        ty = self.resolve_type(&next)?;
                    }
                    let ty = function_storage_local_type(&ty);
                    let whole = matches!(&ty, LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(_, _))
                        && len <= self.raw_type_size_align(&ty)?.0;
                    if whole {
                        record = Some((ty, indices.len()));
                        break;
                    }
                }
                let base = self.pointer_pointee_for_value(&gep.base.value)?;
                if let (Some((_, kept)), Some(base)) = (&record, base) {
                    if const_index(gep.indices.first()) == Some(0) && self.resolve_type(&base)? == self.resolve_type(&gep.source_ty)? {
                        for index in &gep.indices[1..*kept] {
                            path.push(self.value_id(&index.value, &index.ty)?);
                        }
                        dst = gep.base.clone();
                    } else {
                        record = None;
                    }
                } else {
                    record = None;
                }
            }
        }
        let dst = &dst;
        let dst_pointee = match record {
            Some((ty, _)) => ty,
            None => {
                let Some(ty) = self.pointer_pointee_for_value(&dst.value)? else {
                    return Ok(false);
                };
                function_storage_local_type(&self.resolve_type(&ty)?)
            }
        };
        if !matches!(&dst_pointee, LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(_, _)) {
            return Ok(false);
        }
        if len > self.raw_type_size_align(&dst_pointee)?.0 {
            return Ok(false);
        }
        let LlType::Ptr(dst_addrspace) = self.resolve_type(&dst.ty)? else {
            return Ok(false);
        };
        let dst_storage = self.pointer_storage_for(&dst.value, dst_addrspace)?;
        let dst_id = self.value_id(&dst.value, &dst.ty)?;

        let mut scratch = Vec::new();
        let word_shadow = if len.is_multiple_of(4) {
            let mut words = Vec::new();
            for byte in (0..len).step_by(4) {
                words.push((byte, self.emit_memcpy_word_load(src, byte, &mut scratch)?));
            }
            Some(words)
        } else {
            None
        };

        let mut copied_any = false;
        let mut index_path = path;
        let ok = self.emit_raw_to_typed_aggregate_fields(
            src,
            dst_id,
            dst_storage,
            &dst_pointee,
            0,
            &mut index_path,
            len,
            &mut scratch,
            &mut copied_any,
        )?;
        if !ok || !copied_any {
            return Ok(false);
        }
        instructions.extend(scratch);
        if let (LlValue::Local(_), Some(words)) = (&dst.value, word_shadow) {
            self.raw_memcpy_shadows.insert(self.current_tir_inst, words);
        }
        Ok(true)
    }

    #[allow(clippy::too_many_arguments)]
    pub(in crate::native::emitter) fn emit_raw_to_typed_aggregate_fields(
        &mut self,
        src: &RawBufferOffset,
        dst_id: Word,
        dst_storage: StorageClass,
        ty: &LlType,
        base_offset: u64,
        index_path: &mut Vec<Word>,
        len: u64,
        out: &mut Vec<Instruction>,
        copied_any: &mut bool,
    ) -> Result<bool, String> {
        match self.resolve_type(ty)? {
            ref record @ (LlType::Struct(ref fields) | LlType::PackedStruct(ref fields)) => {
                let packed = matches!(record, LlType::PackedStruct(_));
                for index in 0..fields.len() {
                    let (member_off, field) = self.raw_struct_member_layout(fields, index as u64, packed)?;
                    let offset = base_offset + member_off;
                    if offset >= len {
                        break;
                    }
                    let field = function_storage_local_type(&field);
                    let (field_size, _) = self.raw_type_size_align(&field)?;
                    if field_size == 0 {
                        continue;
                    }
                    if offset + field_size > len {
                        return Ok(false);
                    }
                    let idx = self.const_uint(index as u32)?;
                    index_path.push(idx);
                    let ok = self.emit_raw_to_typed_aggregate_fields(
                        src,
                        dst_id,
                        dst_storage,
                        &field,
                        offset,
                        index_path,
                        len,
                        out,
                        copied_any,
                    )?;
                    index_path.pop();
                    if !ok {
                        return Ok(false);
                    }
                }
                Ok(true)
            }
            LlType::Array(elem, count) => {
                let elem = function_storage_local_type(&self.resolve_type(&elem)?);
                let (elem_size, elem_align) = self.raw_type_size_align(&elem)?;
                if elem_size == 0 {
                    return Ok(true);
                }
                let stride = round_up_u64(elem_size, elem_align);
                for i in 0..count as u64 {
                    let offset = base_offset + i * stride;
                    if offset >= len {
                        break;
                    }
                    if offset + elem_size > len {
                        return Ok(false);
                    }
                    let idx = self.const_uint(i as u32)?;
                    index_path.push(idx);
                    let ok = self.emit_raw_to_typed_aggregate_fields(
                        src,
                        dst_id,
                        dst_storage,
                        &elem,
                        offset,
                        index_path,
                        len,
                        out,
                        copied_any,
                    )?;
                    index_path.pop();
                    if !ok {
                        return Ok(false);
                    }
                }
                Ok(true)
            }
            leaf @ (LlType::Int(8 | 16 | 32 | 64)
            | LlType::Half
            | LlType::BFloat
            | LlType::Float
            | LlType::Vector(_, _)) => {
                let Some(value) =
                    self.emit_raw_word_as_typed_memcpy_field(src, base_offset, &leaf, out)?
                else {
                    return Ok(false);
                };
                let dst_ptr_ty = self.ptr_type_id(dst_storage, &leaf)?;
                let dst_field = self.fresh();
                let mut operands = Vec::with_capacity(index_path.len() + 1);
                operands.push(Operand::IdRef(dst_id));
                for idx in index_path.iter() {
                    operands.push(Operand::IdRef(*idx));
                }
                out.push(Self::inst(
                    Op::InBoundsAccessChain,
                    Some(dst_ptr_ty),
                    Some(dst_field),
                    operands,
                ));
                out.push(Self::inst(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(dst_field), Operand::IdRef(value)],
                ));
                *copied_any = true;
                Ok(true)
            }
            _ => Ok(false),
        }
    }

    pub(in crate::native::emitter) fn emit_raw_word_as_typed_memcpy_field(
        &mut self,
        src: &RawBufferOffset,
        offset: u64,
        field: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<Word>, String> {
        if !offset.is_multiple_of(4)
            && !matches!(
                self.resolve_type(field)?,
                LlType::Int(8 | 16) | LlType::Half | LlType::BFloat | LlType::Vector(_, _)
            )
        {
            return Ok(None);
        }
        match self.resolve_type(field)? {
            scalar @ (LlType::Int(8 | 16 | 64) | LlType::Half | LlType::BFloat) => {
                let value = self.fresh();
                self.emit_raw_scalar_load(value, &scalar, src, offset, None, instructions)?;
                Ok(Some(value))
            }
            LlType::Int(32) | LlType::Float => {
                let (field_size, _) = self.raw_type_size_align(field)?;
                if field_size != 4 {
                    return Ok(None);
                }
                let word = self.emit_memcpy_word_load(src, offset, instructions)?;
                self.emit_raw_word_as_typed_scalar(word, field, instructions)
                    .map(Some)
            }
            LlType::Vector(elem, lanes) => {
                let elem = self.resolve_type(&elem)?;
                if !matches!(elem, LlType::Int(8 | 16 | 32 | 64) | LlType::Half | LlType::BFloat | LlType::Float) {
                    return Ok(None);
                }
                let (elem_size, _) = self.raw_type_size_align(&elem)?;
                let vector_ty = self.type_id(field)?;
                let mut values = Vec::with_capacity(lanes as usize);
                for lane in 0..lanes {
                    let at = offset + u64::from(lane) * elem_size;
                    let Some(value) = self.emit_raw_word_as_typed_memcpy_field(src, at, &elem, instructions)? else {
                        return Ok(None);
                    };
                    values.push(Operand::IdRef(value));
                }
                let vector = self.fresh();
                instructions.push(Self::inst(
                    Op::CompositeConstruct,
                    Some(vector_ty),
                    Some(vector),
                    values,
                ));
                Ok(Some(vector))
            }
            _ => Ok(None),
        }
    }

    pub(in crate::native::emitter) fn emit_raw_word_as_typed_scalar(
        &mut self,
        word: Word,
        ty: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        match self.resolve_type(ty)? {
            LlType::Int(32) => Ok(word),
            LlType::Float => {
                let float_ty = self.type_id(&LlType::Float)?;
                let value = self.fresh();
                instructions.push(Self::inst(
                    Op::Bitcast,
                    Some(float_ty),
                    Some(value),
                    vec![Operand::IdRef(word)],
                ));
                Ok(value)
            }
            other => Err(format!(
                "native emitter: raw memcpy scalar field {other:?} is not supported"
            )),
        }
    }

    pub(in crate::native::emitter) fn byte_gep_root_and_const_offset(
        &self,
        ptr: &TypedValue,
    ) -> Result<Option<(Word, u32, i64)>, String> {
        let LlValue::Local(name) = &ptr.value else {
            return Ok(None);
        };
        let Some(provenance) = self.gep_provenance.get(name) else {
            return Ok(None);
        };
        if self.resolve_type(&provenance.source_ty)? != LlType::Int(8) {
            return Ok(None);
        }
        if provenance.indices.len() != 1 {
            return Ok(None);
        }
        let Some(base) = const_index_i64(&provenance.indices[0]) else {
            return Ok(None);
        };
        Ok(Some((provenance.root, provenance.addrspace, base)))
    }

    fn gep_provenance_element_type(&self, ptr: &TypedValue) -> Result<Option<LlType>, String> {
        let LlValue::Local(name) = &ptr.value else {
            return Ok(None);
        };
        let Some(provenance) = self.gep_provenance.get(name) else {
            return Ok(None);
        };
        if provenance.indices.is_empty() {
            return Ok(None);
        }
        Ok(Some(gep_pointee(
            &provenance.source_ty,
            &provenance.indices,
        )?))
    }

    pub(super) fn gep_element_run(
        &mut self,
        ptr: &TypedValue,
        len: u64,
    ) -> Result<Option<(LlType, u32)>, String> {
        let Some(element) = self.gep_provenance_element_type(ptr)? else {
            return Ok(None);
        };
        let element = self.resolve_type(&element)?;
        if matches!(element, LlType::Ptr(_)) {
            return Ok(None);
        }
        let (element_size, _) = self.raw_type_size_align(&element)?;
        if element_size == 0 || !len.is_multiple_of(element_size) {
            return Ok(None);
        }
        let Ok(count) = u32::try_from(len / element_size) else {
            return Ok(None);
        };
        if !self.can_emit_gep_provenance_lane_ptrs(ptr, &element, count)? || self.run_leaves_local_array(ptr, count)? {
            return Ok(None);
        }
        Ok(Some((element, count)))
    }

    fn local_array_range(
        &self,
        ptr: &TypedValue,
        len: u64,
        callee: &str,
    ) -> Result<Option<(Word, LlType, std::ops::Range<u32>)>, String> {
        let (LlType::Ptr(0), LlValue::Local(name)) = (&ptr.ty, &ptr.value) else {
            return Ok(None);
        };
        let Some((root, LlType::Array(elem, _), range)) = self.local_memcpy_array(name, len, callee, false)?
        else {
            return Ok(None);
        };
        let Some((_, declared)) = self.local_array_elements.get(&root) else {
            return Ok(None);
        };
        if elem.as_ref() != declared {
            // Byte fills may cut either end. Local moves still require whole elements.
            let (size, align) = self.raw_type_size_align(declared)?;
            let width = round_up_u64(size, align);
            if *elem != LlType::Int(8)
                || (!callee.starts_with("llvm.memset.")
                    && (!u64::from(range.start).is_multiple_of(width)
                        || !u64::from(range.end).is_multiple_of(width)))
            {
                return Ok(None);
            }
        }
        Ok(Some((root, *elem, range)))
    }

    fn emit_local_array_memop(
        &mut self,
        call: &LlCall,
        len: u64,
        fill: Option<u8>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let Some((root, elem, dst)) =
            self.local_array_range(&call.args[0], len, &call.callee)?
        else {
            if fill.is_some() {
                return Ok(false);
            }
            // The leaf walk reads the whole source before its first store, so any overlap is fine. A constant index past
            // the end of an array has no element to name.
            for ptr in &call.args[..2] {
                let (LlType::Ptr(0 | 3), LlValue::Local(name)) = (&ptr.ty, &ptr.value) else { return Ok(false) };
                if self.raw_offsets.contains_key(name) {
                    return Ok(false);
                }
                if let Some(walk) = self.gep_provenance.get(name) {
                    for depth in 1..walk.indices.len() {
                        let parent = self.resolve_type(&gep_pointee(&walk.source_ty, &walk.indices[..depth])?)?;
                        if matches!(parent, LlType::Array(_, n) | LlType::Vector(_, n)
                            if const_index(walk.indices.get(depth)).is_some_and(|i| i >= n))
                        {
                            return Ok(false);
                        }
                    }
                }
            }
            return self.emit_leaf_memcpy(call, len, instructions);
        };
        let storage = StorageClass::Function;
        let values = if let Some(byte) = fill {
            if let LlType::Vector(lane, lanes) = &elem {
                // the fourth lane of three is padding too
                if self.raw_type_size_align(lane)?.0 * u64::from(*lanes) != self.raw_type_size_align(&elem)?.0 {
                    return Ok(false);
                }
            }
            let bits = LlValue::Int(u64::from_le_bytes([byte; 8]));
            let fill = match &elem {
                LlType::Vector(lane, _) => LlValue::Splat(Box::new(TypedValue {
                    ty: lane.as_ref().clone(), value: bits,
                })),
                _ => bits,
            };
            vec![self.const_initializer_id(&fill, &elem)?; dst.len()]
        } else {
            let Some((src_root, src_elem, src)) =
                self.local_array_range(&call.args[1], len, &call.callee)?
            else {
                return Ok(false);
            };
            if src_root != root || src_elem != elem || src.end <= dst.start || dst.end <= src.start {
                return Ok(false);
            }
            // Snapshot every source before the first overlapping store.
            let ty = self.type_id(&elem)?;
            let mut values = Vec::with_capacity(src.len());
            for index in src {
                let ptr = self.emit_leaf_chain(root, storage, &[index], &elem, instructions)?;
                let value = self.fresh();
                instructions.push(Self::inst(
                    Op::Load, Some(ty), Some(value), vec![Operand::IdRef(ptr)],
                ));
                values.push(value);
            }
            values
        };
        for (index, value) in dst.zip(values) {
            let ptr = self.emit_leaf_chain(root, storage, &[index], &elem, instructions)?;
            instructions.push(Self::inst(
                Op::Store, None, None, vec![Operand::IdRef(ptr), Operand::IdRef(value)],
            ));
        }
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_memset_or_memmove(
        &mut self,
        call: &LlCall,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if call.args.len() != 4 || !matches!(call.args[3].value, LlValue::Bool(false)) {
            return Ok(false);
        }
        let Some(len) = typed_value_u64(&call.args[2]) else { return Ok(false) };
        if len == 0 {
            return Ok(call.callee.starts_with("llvm.memset."));
        }
        if call.callee.starts_with("llvm.memmove.") {
            return self.emit_local_array_memop(call, len, None, instructions);
        }
        if let LlValue::Local(name) = &call.args[0].value {
            if let Some(raw) = self.raw_offsets.get(name).filter(|r| r.device_addr_base.is_some()).cloned() {
                let fill = &call.args[1];
                if fill.ty != LlType::Int(8) || raw.unmodelable {
                    return Ok(false);
                }
                let align = self.memop_alignment(&raw, call.arg_aligns[0]);
                let byte = match fill.value {
                    LlValue::Zero => Some(0),
                    LlValue::SignedInt(n) => Some(n as u64),
                    _ => typed_value_u64(fill),
                };
                let (step, value) = if let Some(byte) = byte {
                    let step = Self::memop_width(align, len);
                    (step, self.const_int(step as u32 * 8, (byte & 255) * 0x01010101)?)
                } else {
                    (1, self.value_id(&fill.value, &fill.ty)?)
                };
                let ty = LlType::Int(step as u32 * 8);
                for byte in (0..len).step_by(step as usize) {
                    self.emit_device_addr_store(&ty, value, &Self::memop_at(&raw, byte)?, instructions)?;
                }
                return Ok(true);
            }
        }
        let byte = match (&call.args[1].ty, &call.args[1].value) {
            (LlType::Int(8), LlValue::Int(v) | LlValue::Hex(v)) => Some(*v as u8),
            (LlType::Int(8), LlValue::SignedInt(v)) => Some(*v as u8),
            (LlType::Int(8), _) if typed_value_is_zero(&call.args[1]) => Some(0),
            _ => None,
        };
        let dst = &call.args[0];
        if let LlValue::Local(name) | LlValue::Global(name) = &dst.value {
            if let Some(raw) = self.raw_offsets.get(name).cloned() {
                if raw.unmodelable {
                    return Err("native emitter: unmodelable memset address".into());
                }
                if let Some(byte) = byte {
                    self.emit_raw_memset(&raw, len, byte, call.arg_aligns.first().copied().flatten(), instructions)?;
                    return Ok(true);
                }
                if raw.addrspace == 1 && call.args[1].ty == LlType::Int(8) {
                    let byte = self.value_id(&call.args[1].value, &call.args[1].ty)?;
                    let uint = self.type_id(&LlType::Int(32))?;
                    let value = self.fresh();
                    instructions.push(Self::inst(Op::UConvert, Some(uint), Some(value), vec![Operand::IdRef(byte)]));
                    for offset in 0..len {
                        self.emit_raw_byte_store_from_u32(value, &raw, offset, instructions)?;
                    }
                    return Ok(true);
                }
                return Ok(false);
            }
        }
        let Some(byte) = byte else { return Ok(false) };
        if self.is_placeholder_pointer(&dst.value) {
            return Ok(false);
        }
        if byte != 0 {
            let LlValue::Local(name) = &dst.value else {
                return self.emit_member_fill(dst, len, byte, instructions);
            };
            // Keep the single composite store for a complete local byte array.
            let array = LlType::Array(Box::new(LlType::Int(8)), len as u32);
            if self.pointer_storage.get(name) != Some(&StorageClass::Function)
                || self.raw_offsets.get(name).is_some_and(|raw| raw.root != *name)
                || len > u64::from(u16::MAX) - 3
                || self.values.get(name).and_then(|(id, _)| self.local_array_elements.get(id).map(|(_, elem)| elem))
                    != Some(&LlType::Int(8))
                || self.pointer_pointee_for_value(&call.args[0].value)? != Some(array.clone())
            {
                return Ok(self.emit_local_array_memop(call, len, Some(byte), instructions)?
                    || self.emit_member_fill(&call.args[0], len, byte, instructions)?);
            }
            let fill = LlValue::Splat(Box::new(call.args[1].clone()));
            let Some(value) = self.const_composite_id(&fill, &array)? else {
                return Ok(false);
            };
            let ptr = self.value_id(&call.args[0].value, &call.args[0].ty)?;
            instructions.push(Self::inst(
                Op::Store, None, None, vec![Operand::IdRef(ptr), Operand::IdRef(value)],
            ));
            return Ok(true);
        }
        if self.emit_byte_pointer_zero_memset(&call.args[0], len, instructions)? {
            return Ok(true);
        }
        let Some(pointee) = self.pointer_pointee_for_value(&call.args[0].value)? else {
            return Ok(false);
        };
        let storage_pointee = function_storage_local_type(&pointee);
        let (size, _) = self.raw_type_size_align(&storage_pointee)?;
        if len != size {
            let dst = &call.args[0];
            let LlType::Ptr(space) = dst.ty else { return Ok(false) };
            let storage = self.pointer_storage_for(&dst.value, space)?;
            let (base, ty, start) = if len < size {
                (self.value_id(&dst.value, &dst.ty)?, storage_pointee, 0)
            } else {
                let Some((base, _, parent, start)) = self.leaf_memcpy_side(dst, len, instructions)?
                else {
                    // A run of elements behind a dynamic index, which stays inside its own array.
                    if self.emit_element_run_zero_memset(dst, len, instructions)? {
                        return Ok(true);
                    }
                    return Err("native emitter: memset exceeds the known destination range".into());
                };
                if storage == StorageClass::Function
                    && matches!(&parent, LlType::Array(elem, _) if matches!(**elem, LlType::Ptr(_)))
                {
                    return self.zero_pointer_slots(base, &parent, start, len, instructions);
                }
                (base, parent, start)
            };
            let mut cursor = start;
            let end = start + len;
            if self.emit_typed_fill_range(
                base, storage, &ty, 0, 0, &mut cursor, end, &mut Vec::new(), instructions,
            )? && cursor == end {
                return Ok(true);
            }
            return Err(format!("native emitter: memset cannot cover bytes {start}..{end} of {ty:?}"));
        }
        let ptr = self.value_id(&call.args[0].value, &call.args[0].ty)?;
        let zero = self.const_null(&storage_pointee)?;
        instructions.push(Self::inst(
            Op::Store,
            None,
            None,
            vec![Operand::IdRef(ptr), Operand::IdRef(zero)],
        ));
        Ok(true)
    }

    /// A byte other than zero, over the numbers of a variable that is no plain array.
    fn emit_member_fill(
        &mut self,
        dst: &TypedValue,
        len: u64,
        byte: u8,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        staged_emit(instructions, |instructions| {
            let (base, storage, parent, start) = if let Some(side) = self.leaf_memcpy_side(dst, len, instructions)? {
                side
            } else {
                let LlType::Ptr(space) = dst.ty else { return Ok(false) };
                let Some(ty) = self.pointer_pointee_for_value(&dst.value)? else { return Ok(false) };
                if len > self.raw_type_size_align(&ty)?.0 {
                    return Ok(false);
                }
                (self.value_id(&dst.value, &dst.ty)?, self.pointer_storage_for(&dst.value, space)?, ty, 0)
            };
            let (mut cursor, end) = (start, start + len);
            Ok(self.emit_typed_fill_range(
                base, storage, &parent, byte, 0, &mut cursor, end, &mut Vec::new(), instructions,
            )? && cursor == end)
        })
    }

    /// A run may continue past the end of its array or vector in a buffer, where the index is only a byte step. In a variable
    /// the elements after it do not exist, so the copy has to name the fields that follow.
    fn run_leaves_local_array(&mut self, ptr: &TypedValue, count: u32) -> Result<bool, String> {
        if self.run_leaves_member_array(ptr, count)? {
            return Ok(true);
        }
        let LlValue::Local(name) = &ptr.value else {
            return Ok(false);
        };
        let Some(provenance) = self.gep_provenance.get(name).cloned() else {
            return Ok(false);
        };
        let Some((last, parent)) = provenance.indices.split_last() else {
            return Ok(false);
        };
        if parent.is_empty()
            || !matches!(
                self.pointer_storage_for(&ptr.value, provenance.addrspace)?,
                StorageClass::Function | StorageClass::Private | StorageClass::Workgroup
            )
        {
            return Ok(false);
        }
        let parent = self.resolve_type(&gep_pointee(&provenance.source_ty, parent)?)?;
        let (LlType::Array(_, len) | LlType::Vector(_, len)) = parent else {
            return Ok(false);
        };
        let start = const_index_i64(last).unwrap_or(0).max(0) as u64;
        Ok(start + u64::from(count) > u64::from(len))
    }

    /// The same for an array that is one of several members of a struct: nothing carries an index out of it, so
    /// no access may name elements past its end. A run-time index stays inside only if it is a multiple of the run.
    pub(super) fn run_leaves_member_array(&self, ptr: &TypedValue, count: u32) -> Result<bool, String> {
        let LlValue::Local(name) = &ptr.value else {
            return Ok(false);
        };
        let Some(provenance) = self.gep_provenance.get(name) else {
            return Ok(false);
        };
        let indices = &provenance.indices;
        if count < 2 || indices.len() < 3 {
            return Ok(false);
        }
        let memory = matches!(
            self.pointer_storage_for(&ptr.value, provenance.addrspace)?,
            StorageClass::Function | StorageClass::Private | StorageClass::Workgroup
        );
        let outer = self.resolve_type(&gep_pointee(&provenance.source_ty, &indices[..indices.len() - 2])?)?;
        let parent = self.resolve_type(&gep_pointee(&provenance.source_ty, &indices[..indices.len() - 1])?)?;
        let vector = matches!(parent, LlType::Vector(..));
        let (LlType::Struct(fields) | LlType::PackedStruct(fields), LlType::Array(_, len) | LlType::Vector(_, len)) =
            (outer, parent)
        else {
            return Ok(false);
        };
        // An array in a buffer goes on past its end, the lanes of a vector do not.
        if !memory && !vector {
            return Ok(false);
        }
        let last = &indices[indices.len() - 1];
        // With three indices the pointer names the struct itself: no array around it takes a carry.
        Ok((fields.len() > 1 || vector && indices.len() == 3)
            && match const_index_i64(last) {
                Some(start) => start.max(0) as u64 + u64::from(count) > u64::from(len),
                None => len % count != 0 || self.int_value_alignment(&last.value) % u64::from(count) != 0,
            })
    }

    fn emit_element_run_zero_memset(
        &mut self,
        dst: &TypedValue,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let Some((element, count)) = self.gep_element_run(dst, len)? else {
            return Ok(false);
        };
        let zero = self.const_null(&element)?;
        let mut staged = Vec::new();
        for lane in 0..count {
            let Some(pointer) =
                self.emit_gep_provenance_lane_ptr(dst, &element, lane, &mut staged)?
            else {
                return Ok(false);
            };
            staged.push(Self::inst(
                Op::Store,
                None,
                None,
                vec![Operand::IdRef(pointer), Operand::IdRef(zero)],
            ));
        }
        instructions.extend(staged);
        Ok(true)
    }

    // Local pointer tables are stored as integer arrays. Preserve untouched slots in one store.
    fn zero_pointer_slots(
        &mut self,
        base: Word,
        parent: &LlType,
        start: u64,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let LlType::Array(elem, _) = function_storage_local_type(parent) else { return Ok(false) };
        let width = self.raw_type_size_align(&elem)?.0;
        if !start.is_multiple_of(width) || !len.is_multiple_of(width) {
            return Ok(false);
        }
        let ty = self.type_id(&function_storage_local_type(parent))?;
        let zero = self.const_null(&elem)?;
        let mut table = self.fresh();
        instructions.push(Self::inst(Op::Load, Some(ty), Some(table), vec![Operand::IdRef(base)]));
        for index in start / width..(start + len) / width {
            let next = self.fresh();
            instructions.push(Self::inst(
                Op::CompositeInsert, Some(ty), Some(next),
                vec![Operand::IdRef(zero), Operand::IdRef(table), Operand::LiteralBit32(index as u32)],
            ));
            table = next;
        }
        instructions.push(Self::inst(
            Op::Store, None, None, vec![Operand::IdRef(base), Operand::IdRef(table)],
        ));
        Ok(true)
    }

    #[allow(clippy::too_many_arguments)]
    fn emit_typed_fill_range(
        &mut self,
        base: Word,
        storage: StorageClass,
        ty: &LlType,
        byte: u8,
        offset: u64,
        cursor: &mut u64,
        end: u64,
        indices: &mut Vec<Word>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        staged_emit(instructions, |instructions| {
            let ty = function_storage_local_type(&self.resolve_type(ty)?);
            let (size, _) = self.raw_type_size_align(&ty)?;
            let object_end = offset.checked_add(size).ok_or("native emitter: memset range overflow")?;
            if size == 0 || object_end <= *cursor || *cursor == end {
                return Ok(true);
            }
            // Members are walked in order, so a gap before this one is padding, which a typed variable does not have.
            // It counts as zero where the object is read as bytes, so any other byte would be lost.
            if offset > *cursor {
                if byte != 0 {
                    return Ok(false);
                }
                *cursor = offset.min(end);
                if *cursor == end {
                    return Ok(true);
                }
            }
            // Zero is one store for any object, every other byte goes into the numbers.
            let number = matches!(ty, LlType::Int(8 | 16 | 32 | 64) | LlType::Float | LlType::Half);
            let whole = offset == *cursor && object_end <= end;
            // The other bytes of a number may be written by another thread at the same time, unless the memory is this thread's own.
            if number && !whole && !matches!(storage, StorageClass::Function | StorageClass::Private) {
                return Ok(false);
            }
            if number || (whole && byte == 0) {
                let start = *cursor - offset;
                *cursor = object_end.min(end);
                let pointer = if indices.is_empty() {
                    base
                } else {
                    let pointer_type = self.ptr_type_id(storage, &ty)?;
                    let pointer = self.fresh();
                    let mut operands = Vec::with_capacity(indices.len() + 1);
                    operands.push(Operand::IdRef(base));
                    operands.extend(indices.iter().copied().map(Operand::IdRef));
                    instructions.push(Self::inst(
                        Op::InBoundsAccessChain,
                        Some(pointer_type),
                        Some(pointer),
                        operands,
                    ));
                    pointer
                };
                let bits = u64::from_le_bytes([byte; 8]);
                let value = if !whole {
                    // Preserve the other bytes at either end of a fill on a typed variable.
                    let width = size as u32 * 8;
                    let int = self.type_id(&LlType::Int(width))?;
                    let scalar = self.type_id(&ty)?;
                    let mask = ((1u64 << ((*cursor - offset - start) * 8)) - 1) << (start * 8);
                    let keep = self.const_int(width, !mask)?;
                    let fill = self.const_int(width, bits & mask)?;
                    let mut emit = |op, ty, operands| {
                        let id = self.fresh();
                        instructions.push(Self::inst(op, Some(ty), Some(id), operands));
                        id
                    };
                    let old = emit(Op::Load, scalar, vec![Operand::IdRef(pointer)]);
                    let old = if scalar == int { old } else { emit(Op::Bitcast, int, vec![Operand::IdRef(old)]) };
                    let rest = emit(Op::BitwiseAnd, int, vec![Operand::IdRef(old), Operand::IdRef(keep)]);
                    let new = emit(Op::BitwiseOr, int, vec![Operand::IdRef(rest), Operand::IdRef(fill)]);
                    if scalar == int { new } else { emit(Op::Bitcast, scalar, vec![Operand::IdRef(new)]) }
                } else if byte == 0 {
                    self.const_null(&ty)?
                } else {
                    self.const_initializer_id(&LlValue::Int(bits), &ty)?
                };
                instructions.push(Self::inst(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(pointer), Operand::IdRef(value)],
                ));
                return Ok(true);
            }
            match ty {
                ref record @ (LlType::Struct(ref fields) | LlType::PackedStruct(ref fields)) => {
                    let packed = matches!(record, LlType::PackedStruct(_));
                    let mut next = 0;
                    for (index, field) in fields.iter().enumerate() {
                        if *cursor == end {
                            break;
                        }
                        let (size, align) = crate::layout::struct_field_layout(self.raw_type_size_align(field)?, packed);
                        let member_offset = round_up_u64(next, align);
                        next = member_offset + round_up_u64(size, align);
                        let index = self.const_uint(index as u32)?;
                        indices.push(index);
                        let supported = self.emit_typed_fill_range(
                            base,
                            storage,
                            field,
                            byte,
                            offset.checked_add(member_offset).ok_or_else(|| {
                                "native emitter: partial memset struct offset overflows u64"
                                    .to_string()
                            })?,
                            cursor,
                            end,
                            indices,
                            instructions,
                        )?;
                        indices.pop();
                        if !supported {
                            return Ok(false);
                        }
                    }
                    let padded = object_end.min(end) > *cursor;
                    *cursor = object_end.min(end).max(*cursor);
                    Ok(byte == 0 || !padded)
                }
                LlType::Array(elem, count) | LlType::Vector(elem, count) => {
                    let elem = function_storage_local_type(&self.resolve_type(&elem)?);
                    let (elem_size, elem_align) = self.raw_type_size_align(&elem)?;
                    let stride = round_up_u64(elem_size, elem_align);
                    if stride == 0 {
                        return Ok(false);
                    }
                    for index in ((*cursor - offset) / stride) as u32..count {
                        if *cursor == end {
                            break;
                        }
                        let index_id = self.const_uint(index)?;
                        indices.push(index_id);
                        let element_offset = u64::from(index)
                            .checked_mul(stride)
                            .and_then(|relative| offset.checked_add(relative))
                            .ok_or_else(|| {
                                "native emitter: partial memset aggregate offset overflows u64"
                                    .to_string()
                            })?;
                        let supported = self.emit_typed_fill_range(
                            base,
                            storage,
                            &elem,
                            byte,
                            element_offset,
                            cursor,
                            end,
                            indices,
                            instructions,
                        )?;
                        indices.pop();
                        if !supported {
                            return Ok(false);
                        }
                    }
                    // Whatever is left of this object is its tail padding.
                    let padded = object_end.min(end) > *cursor;
                    *cursor = object_end.min(end).max(*cursor);
                    Ok(byte == 0 || !padded)
                }
                _ => Ok(false),
            }
        })
    }

    fn emit_raw_memset(
        &mut self,
        raw: &RawBufferOffset,
        len: u64,
        fill: u8,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        // A function-local aggregate modelled as a byte array has no words to mask: fill it byte by byte, the way a
        // plain i8 store into it is lowered. The word path would index into one of its bytes.
        if let Some(count) = self.raw_byte_array_root_len(raw) {
            if matches!(raw.addrspace, 0 | 3)
                && !self.byte_range_fits(raw, len, count)
            {
                return Err(format!("native emitter: llvm.memset.p{} exceeds the known byte array range", raw.addrspace));
            }
            let fill_byte = if fill == 0 { self.const_null(&LlType::Int(8))? } else { self.const_int(8, u64::from(fill))? };
            let mut staged = Vec::new();
            let mut byte_array = true;
            for byte in 0..len {
                if !self.emit_raw_byte_array_integer_store(
                    &LlType::Int(8), fill_byte, raw, byte, None, &mut staged,
                )? {
                    byte_array = false;
                    break;
                }
            }
            if byte_array {
                instructions.extend(staged);
                return Ok(());
            }
        }
        let pattern = self.const_uint(u32::from_le_bytes([fill; 4]))?;
        let mut offset = 0;
        while offset < len {
            if len - offset >= 4 && self.raw_offset_aligned_to(raw, offset, 4) {
                self.emit_raw_word_store_for_access(raw, offset, pattern, access_align, instructions)?;
                offset += 4;
            } else {
                self.emit_raw_byte_store_from_u32(pattern, raw, offset, instructions)?;
                offset += 1;
            }
        }
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_byte_pointer_zero_memset(
        &mut self,
        dst: &TypedValue,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if let LlValue::Local(name) = &dst.value {
            if let Some(padding) = self.workgroup_padding_byte_pointers.get(name).cloned() {
                if self.struct_range_is_padding(&padding.struct_ty, padding.byte_offset, len)? {
                    return Ok(true);
                }
                return Err(format!(
                    "native emitter: zero memset from Workgroup struct padding offset {} spans non-padding bytes",
                    padding.byte_offset
                ));
            }
        }
        let Some(pointee) = self.pointer_pointee_for_value(&dst.value)? else {
            return Ok(false);
        };
        if self.resolve_type(&pointee)? != LlType::Int(8) {
            return Ok(false);
        }
        let LlType::Ptr(addrspace) = self.resolve_type(&dst.ty)? else {
            return Ok(false);
        };
        let storage = self.pointer_storage_for(&dst.value, addrspace)?;
        if len > 1 && matches!(storage, StorageClass::Function | StorageClass::Private | StorageClass::Workgroup) {
            return Ok(false);
        }
        let access_op = if ptr_access_chain_allowed_storage(storage) {
            Op::PtrAccessChain
        } else {
            Op::InBoundsAccessChain
        };
        let ptr_ty = self.ptr_type_id(storage, &LlType::Int(8))?;
        let ptr = self.value_id(&dst.value, &dst.ty)?;
        let zero = self.const_null(&LlType::Int(8))?;
        for byte in 0..len {
            let store_ptr = if byte == 0 {
                ptr
            } else {
                let index = self.const_uint(u32::try_from(byte).map_err(|_| {
                    format!("native emitter: memset byte offset {byte} exceeds u32")
                })?)?;
                let byte_ptr = self.fresh();
                instructions.push(Self::inst(
                    access_op,
                    Some(ptr_ty),
                    Some(byte_ptr),
                    vec![Operand::IdRef(ptr), Operand::IdRef(index)],
                ));
                byte_ptr
            };
            instructions.push(Self::inst(
                Op::Store,
                None,
                None,
                vec![Operand::IdRef(store_ptr), Operand::IdRef(zero)],
            ));
        }
        Ok(true)
    }

    pub(in crate::native::emitter) fn struct_range_is_padding(
        &self,
        struct_ty: &LlType,
        byte_offset: u64,
        len: u64,
    ) -> Result<bool, String> {
        let LlType::Struct(fields) = self.resolve_type(struct_ty)? else {
            return Ok(false);
        };
        let end = byte_offset.checked_add(len).ok_or_else(|| {
            "native emitter: Workgroup padding byte range overflows u64".to_string()
        })?;
        let (struct_size, _) = self.raw_type_size_align(struct_ty)?;
        if len == 0 || end > struct_size {
            return Ok(false);
        }
        let mut member_offset = 0u64;
        for field in &fields {
            let (field_size, field_align) = self.raw_type_size_align(field)?;
            member_offset = round_up_u64(member_offset, field_align);
            let member_end = member_offset.checked_add(field_size).ok_or_else(|| {
                "native emitter: Workgroup struct member range overflows u64".to_string()
            })?;
            if byte_offset < member_end && end > member_offset {
                return Ok(false);
            }
            member_offset = member_end;
        }
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_typed_memcpy(
        &mut self,
        call: &LlCall,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let start = instructions.len();
        let done = self.emit_member_memcpy(call, instructions)?;
        if done {
            self.state_copy_aligns(call, &instructions[start.min(instructions.len())..])?;
        }
        Ok(done)
    }

    /// A copy member by member is made of accesses of the members' own sizes. Where the call promises less, or the
    /// record is packed, the accesses have to say so; what the address proves still counts, see `apply_air_access_aligns`.
    fn state_copy_aligns(&mut self, call: &LlCall, copied: &[Instruction]) -> Result<(), String> {
        fn holds_packed(ty: &LlType) -> bool {
            match ty {
                LlType::PackedStruct(_) => true,
                LlType::Struct(fields) => fields.iter().any(holds_packed),
                LlType::Array(elem, _) => holds_packed(elem),
                _ => false,
            }
        }
        for (side, op) in [(0, Op::Store), (1, Op::Load)] {
            let (Some(pointer), Some(stated)) = (call.args.get(side), call.arg_aligns.get(side)) else { continue };
            if !matches!(self.resolve_type(&pointer.ty)?, LlType::Ptr(1 | 2)) {
                continue;
            }
            let stated = stated.unwrap_or(1).min(16) as u32;
            let packed = match self.pointer_pointee_for_value(&pointer.value)? {
                Some(pointee) => holds_packed(&self.resolve_type(&pointee)?),
                None => false,
            };
            let claim = if packed || stated < 4 { 1 } else { stated };
            if claim >= 8 {
                continue;
            }
            let types = &self.module.types_global_values;
            let definition = |id: Word| types.iter().find(|i| i.result_id == Some(id));
            let mut value_types = HashMap::default();
            for i in copied {
                if let (Some(id), Some(ty)) = (i.result_id, i.result_type) {
                    value_types.insert(id, ty);
                }
            }
            let size = |ty: Word| -> Option<(u32, u32)> {
                let scalar = |ty: Word| match (definition(ty)?.class.opcode, definition(ty)?.operands.first()?) {
                    (Op::TypeInt | Op::TypeFloat, Operand::LiteralBit32(bits)) => Some(bits / 8),
                    _ => None,
                };
                match (definition(ty)?.class.opcode, definition(ty)?.operands.as_slice()) {
                    (Op::TypeVector, [Operand::IdRef(lane), Operand::LiteralBit32(lanes)]) => {
                        Some((scalar(*lane)?, scalar(*lane)? * lanes))
                    }
                    _ => Some((scalar(ty)?, scalar(ty)?)),
                }
            };
            let mut notes = Vec::new();
            for i in copied.iter().filter(|i| i.class.opcode == op) {
                let Some(Operand::IdRef(at)) = i.operands.first() else { continue };
                let moved = match i.operands.get(1) {
                    Some(Operand::IdRef(value)) if op == Op::Store => value_types.get(value).copied(),
                    _ => i.result_type,
                };
                if let Some((_, bytes)) = moved.and_then(size).filter(|(scalar, _)| claim < *scalar) {
                    notes.push((*at, (claim, bytes)));
                }
            }
            self.emit_sidecar.air_access_aligns.extend(notes);
        }
        Ok(())
    }

    fn emit_member_memcpy(
        &mut self,
        call: &LlCall,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if self.emit_typed_memcpy_paths(call, instructions)? {
            return Ok(true);
        }
        if !call.callee.starts_with("llvm.memcpy.")
            || call.args.len() != 4
            || !matches!(call.args[3].value, LlValue::Bool(false))
        {
            return Ok(false);
        }
        let Some(len) = typed_value_u64(&call.args[2]) else {
            return Ok(false);
        };
        if len == 0 {
            return Ok(false);
        }
        self.emit_leaf_memcpy(call, len, instructions)
    }

    fn emit_typed_memcpy_paths(
        &mut self,
        call: &LlCall,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        staged_emit(instructions, |instructions| {
            if !call.callee.starts_with("llvm.memcpy.") {
                return Ok(false);
            }
            if call.args.len() != 4 || !matches!(call.args[3].value, LlValue::Bool(false)) {
                return Ok(false);
            }
            let Some(len) = typed_value_u64(&call.args[2]) else {
                return Ok(false);
            };
            if len == 0 {
                return Ok(true);
            }
            if call.args[..2].iter().any(|arg| self.is_placeholder_pointer(&arg.value)) {
                return Ok(false);
            }
            let Some(dst_pointee) = self.pointer_pointee_for_value(&call.args[0].value)? else {
                return Ok(false);
            };
            let Some(src_pointee) = self.pointer_pointee_for_value(&call.args[1].value)? else {
                return Ok(false);
            };
            let dst_pointee = self.resolve_type(&dst_pointee)?;
            let src_pointee = self.resolve_type(&src_pointee)?;
            let copy_pointee = function_storage_local_type(&src_pointee);
            let (copy_size, _) = self.raw_type_size_align(&copy_pointee)?;
            if len > copy_size {
                return self.emit_element_run_memcpy(
                    &call.args[0],
                    &call.args[1],
                    len,
                    instructions,
                );
            }
            if len < copy_size {
                if !types_compatible(&dst_pointee, &src_pointee) {
                    return self.emit_prefix_source_struct_memcpy(
                        &call.args[0],
                        &call.args[1],
                        &dst_pointee,
                        &src_pointee,
                        len,
                        instructions,
                    );
                }
                let LlType::Struct(fields) = &function_storage_local_type(&src_pointee) else {
                    return Ok(false);
                };
                let LlType::Ptr(dst_addrspace) = self.resolve_type(&call.args[0].ty)? else {
                    return Ok(false);
                };
                let LlType::Ptr(src_addrspace) = self.resolve_type(&call.args[1].ty)? else {
                    return Ok(false);
                };
                let dst_storage = self.pointer_storage_for(&call.args[0].value, dst_addrspace)?;
                let src_storage = self.pointer_storage_for(&call.args[1].value, src_addrspace)?;
                let dst = self.value_id(&call.args[0].value, &call.args[0].ty)?;
                let src = self.value_id(&call.args[1].value, &call.args[1].ty)?;
                return self.emit_prefix_struct_memcpy(
                    dst,
                    src,
                    dst_storage,
                    src_storage,
                    fields,
                    fields,
                    len,
                    instructions,
                );
            }

            let LlType::Ptr(dst_addrspace) = self.resolve_type(&call.args[0].ty)? else {
                return Ok(false);
            };
            let LlType::Ptr(src_addrspace) = self.resolve_type(&call.args[1].ty)? else {
                return Ok(false);
            };
            let dst_storage = self.pointer_storage_for(&call.args[0].value, dst_addrspace)?;
            let src_storage = self.pointer_storage_for(&call.args[1].value, src_addrspace)?;
            let src = self.value_id(&call.args[1].value, &call.args[1].ty)?;
            if self.can_emit_whole_copy_memory(
                &dst_pointee,
                &src_pointee,
                dst_storage,
                src_storage,
            )? {
                let dst = self.value_id(&call.args[0].value, &call.args[0].ty)?;
                self.emit_copy_memory(dst, src, dst_storage, &dst_pointee, instructions)?;
                return Ok(true);
            }

            if let LlType::Array(dst_element, count) = &dst_pointee {
                if *count > 0 && len == copy_size && types_compatible(dst_element, &src_pointee) {
                    let dst = self.value_id(&call.args[0].value, &call.args[0].ty)?;
                    let dst_element = function_storage_local_type(dst_element);
                    let dst_ptr_ty = self.ptr_type_id(dst_storage, &dst_element)?;
                    let dst_element_ptr = self.fresh();
                    let zero = self.const_uint(0)?;
                    instructions.push(Self::inst(
                        Op::InBoundsAccessChain,
                        Some(dst_ptr_ty),
                        Some(dst_element_ptr),
                        vec![Operand::IdRef(dst), Operand::IdRef(zero)],
                    ));
                    return self.emit_aggregate_memcpy(
                        dst_element_ptr,
                        src,
                        dst_storage,
                        src_storage,
                        &dst_element,
                        &src_pointee,
                        len,
                        instructions,
                    );
                }
            }

            if matches!(src_pointee, LlType::Struct(_))
                && self.emit_prefix_source_struct_memcpy(
                    &call.args[0],
                    &call.args[1],
                    &dst_pointee,
                    &src_pointee,
                    len,
                    instructions,
                )?
            {
                return Ok(true);
            }

            if let (LlType::Struct(dst_fields), LlType::Struct(src_fields)) =
                (&dst_pointee, &src_pointee)
            {
                if self.struct_prefix_fields_compatible(dst_fields, src_fields)? {
                    let dst = self.value_id(&call.args[0].value, &call.args[0].ty)?;
                    return self.emit_prefix_struct_memcpy(
                        dst,
                        src,
                        dst_storage,
                        src_storage,
                        dst_fields,
                        src_fields,
                        len,
                        instructions,
                    );
                }
            }

            if let (LlType::Array(dst_elem, dst_len), LlType::Array(src_elem, src_len)) =
                (&dst_pointee, &src_pointee)
            {
                if dst_len != src_len || !types_compatible(dst_elem, src_elem) {
                    return Ok(false);
                }
                let dst = self.value_id(&call.args[0].value, &call.args[0].ty)?;
                return self.emit_prefix_array_memcpy(
                    dst,
                    src,
                    dst_storage,
                    src_storage,
                    dst_elem,
                    src_elem,
                    *src_len,
                    len,
                    instructions,
                );
            }

            if let LlType::Struct(fields) = &dst_pointee {
                let Some(field) = fields.first() else {
                    return Ok(false);
                };
                if !types_compatible(field, &src_pointee) {
                    return Ok(false);
                }
                let dst_field_pointee = function_storage_local_type(field);
                let field_ptr_ty = self.ptr_type_id(dst_storage, &dst_field_pointee)?;
                let base = self.value_id(&call.args[0].value, &call.args[0].ty)?;
                let zero = self.const_uint(0)?;
                let field_ptr = self.fresh();
                instructions.push(Self::inst(
                    Op::InBoundsAccessChain,
                    Some(field_ptr_ty),
                    Some(field_ptr),
                    vec![Operand::IdRef(base), Operand::IdRef(zero)],
                ));
                return self.emit_aggregate_memcpy(
                    field_ptr,
                    src,
                    dst_storage,
                    src_storage,
                    &dst_field_pointee,
                    &src_pointee,
                    len,
                    instructions,
                );
            }

            Ok(false)
        })
    }

    pub(in crate::native::emitter) fn struct_prefix_fields_compatible(
        &self,
        dst_fields: &[LlType],
        src_fields: &[LlType],
    ) -> Result<bool, String> {
        if src_fields.len() > dst_fields.len() {
            return Ok(false);
        }
        for index in 0..src_fields.len() {
            let (dst_offset, dst_field) = self.raw_struct_member(dst_fields, index as u64)?;
            let (src_offset, src_field) = self.raw_struct_member(src_fields, index as u64)?;
            if dst_offset != src_offset {
                return Ok(false);
            }
            let dst_field = function_storage_local_type(&dst_field);
            let src_field = function_storage_local_type(&src_field);
            if !types_compatible(&dst_field, &src_field) {
                return Ok(false);
            }
        }
        Ok(true)
    }

    pub(in crate::native::emitter) fn can_emit_whole_copy_memory(
        &mut self,
        dst_pointee: &LlType,
        src_pointee: &LlType,
        dst_storage: StorageClass,
        src_storage: StorageClass,
    ) -> Result<bool, String> {
        let dst_ty = function_storage_local_type(dst_pointee);
        let src_ty = function_storage_local_type(src_pointee);
        if self.type_id(&dst_ty)? != self.type_id(&src_ty)? {
            return Ok(false);
        }
        if (is_copy_memory_aggregate(&dst_ty) || is_copy_memory_aggregate(&src_ty))
            && (is_interface_backed_copy_storage(dst_storage)
                || is_interface_backed_copy_storage(src_storage))
        {
            return Ok(false);
        }
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_copy_memory(
        &mut self,
        dst: Word,
        src: Word,
        dst_storage: StorageClass,
        pointee: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if !is_interface_backed_copy_storage(dst_storage) {
            instructions.push(Self::inst(
                Op::CopyMemory,
                None,
                None,
                vec![Operand::IdRef(dst), Operand::IdRef(src)],
            ));
            return Ok(());
        }
        let object_ty = self.type_id(&function_storage_local_type(pointee))?;
        let object = self.fresh();
        instructions.push(Self::inst(
            Op::Load,
            Some(object_ty),
            Some(object),
            vec![Operand::IdRef(src)],
        ));
        instructions.push(Self::inst(
            Op::Store,
            None,
            None,
            vec![Operand::IdRef(dst), Operand::IdRef(object)],
        ));
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_aggregate_memcpy(
        &mut self,
        dst: Word,
        src: Word,
        dst_storage: StorageClass,
        src_storage: StorageClass,
        dst_pointee: &LlType,
        src_pointee: &LlType,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if len == 0 {
            return Ok(true);
        }
        // `a.rows = b.rows` copies less than the record that both addresses name: only its first members.
        let size = self.raw_type_size_align(src_pointee)?.0;
        let covered = len >= size || matches!(src_pointee, LlType::Vector(_, 3)) && len >= size / 4 * 3;
        if covered && self.can_emit_whole_copy_memory(dst_pointee, src_pointee, dst_storage, src_storage)? {
            self.emit_copy_memory(dst, src, dst_storage, dst_pointee, instructions)?;
            return Ok(true);
        }

        let dst_pointee = function_storage_local_type(dst_pointee);
        let src_pointee = function_storage_local_type(src_pointee);
        match (&dst_pointee, &src_pointee) {
            (LlType::Struct(dst_fields), LlType::Struct(src_fields)) => {
                if !self.struct_prefix_fields_compatible(dst_fields, src_fields)? {
                    return Ok(false);
                }
                self.emit_prefix_struct_memcpy(
                    dst,
                    src,
                    dst_storage,
                    src_storage,
                    dst_fields,
                    src_fields,
                    len,
                    instructions,
                )
            }
            (LlType::Array(dst_elem, dst_len), LlType::Array(src_elem, src_len)) => {
                if dst_len != src_len || !types_compatible(dst_elem, src_elem) {
                    return Ok(false);
                }
                self.emit_prefix_array_memcpy(
                    dst,
                    src,
                    dst_storage,
                    src_storage,
                    dst_elem,
                    src_elem,
                    *src_len,
                    len,
                    instructions,
                )
            }
            _ => Ok(false),
        }
    }

    pub(in crate::native::emitter) fn emit_prefix_source_struct_memcpy(
        &mut self,
        dst_arg: &TypedValue,
        src_arg: &TypedValue,
        dst_pointee: &LlType,
        src_pointee: &LlType,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        staged_emit(instructions, |instructions| {
            let LlType::Struct(src_fields) = src_pointee else {
                return Ok(false);
            };
            if src_fields.is_empty() {
                return Ok(false);
            }
            let (src_offset, src_field) = self.raw_struct_member(src_fields, 0)?;
            if src_offset != 0 {
                return Ok(false);
            }
            let src_field = function_storage_local_type(&src_field);
            let dst_pointee = function_storage_local_type(dst_pointee);
            let (dst_copy_pointee, decay_destination_array) = match &dst_pointee {
                LlType::Array(element, count)
                    if *count > 0 && types_compatible(element, &src_field) =>
                {
                    (function_storage_local_type(element), true)
                }
                _ if types_compatible(&dst_pointee, &src_field) => (dst_pointee.clone(), false),
                _ => return Ok(false),
            };
            let (field_size, _) = self.raw_type_size_align(&src_field)?;
            if len > field_size {
                return Ok(false);
            }

            let LlType::Ptr(dst_addrspace) = self.resolve_type(&dst_arg.ty)? else {
                return Ok(false);
            };
            let LlType::Ptr(src_addrspace) = self.resolve_type(&src_arg.ty)? else {
                return Ok(false);
            };
            let dst_storage = self.pointer_storage_for(&dst_arg.value, dst_addrspace)?;
            let src_storage = self.pointer_storage_for(&src_arg.value, src_addrspace)?;
            let mut dst = self.value_id(&dst_arg.value, &dst_arg.ty)?;
            let src = self.value_id(&src_arg.value, &src_arg.ty)?;
            let zero = self.const_uint(0)?;
            if decay_destination_array {
                let dst_ptr_ty = self.ptr_type_id(dst_storage, &dst_copy_pointee)?;
                let dst_element = self.fresh();
                instructions.push(Self::inst(
                    Op::InBoundsAccessChain,
                    Some(dst_ptr_ty),
                    Some(dst_element),
                    vec![Operand::IdRef(dst), Operand::IdRef(zero)],
                ));
                dst = dst_element;
            }
            let src_ptr_ty = self.ptr_type_id(src_storage, &src_field)?;
            let src_field_ptr = self.fresh();
            instructions.push(Self::inst(
                Op::InBoundsAccessChain,
                Some(src_ptr_ty),
                Some(src_field_ptr),
                vec![Operand::IdRef(src), Operand::IdRef(zero)],
            ));
            self.emit_aggregate_memcpy(
                dst,
                src_field_ptr,
                dst_storage,
                src_storage,
                &dst_copy_pointee,
                &src_field,
                len,
                instructions,
            )
        })
    }

    fn emit_leaf_memcpy(
        &mut self,
        call: &LlCall,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let dst = &call.args[0];
        let src = &call.args[1];
        let moving = call.callee.starts_with("llvm.memmove.");
        if crate::env_vars::no_leaf_memcpy() {
            return Ok(false);
        }
        if self.is_placeholder_pointer(&dst.value) || self.is_placeholder_pointer(&src.value) {
            return Ok(false);
        }
        staged_emit(instructions, |instructions| {
            let Some((dst_base, dst_storage, dst_agg, dst_start)) =
                self.leaf_memcpy_side(dst, len, instructions)?
            else {
                return Ok(false);
            };
            let Some((src_base, src_storage, src_agg, src_start)) =
                self.leaf_memcpy_side(src, len, instructions)?
            else {
                return Ok(false);
            };
            // A constant table is a Private variable: it can be read leaf by leaf, never written. Other Private
            // sources stand for bound resources, whose handles are not integers to copy.
            if dst_storage == StorageClass::Private
                || (src_storage == StorageClass::Private && src.ty != LlType::Ptr(2))
                || [dst_storage, src_storage].contains(&StorageClass::PhysicalStorageBuffer)
            {
                return Ok(false);
            }
            let mut dst_leaves = Vec::new();
            let mut src_leaves = Vec::new();
            if !self.collect_memcpy_leaves(
                &dst_agg,
                0,
                dst_start,
                dst_start + len,
                &mut Vec::new(),
                &mut dst_leaves,
            )? || !self.collect_memcpy_leaves(
                &src_agg,
                0,
                src_start,
                src_start + len,
                &mut Vec::new(),
                &mut src_leaves,
            )? {
                return Ok(false);
            }
            let bytes = |leaves: &[(u64, Vec<u32>, LlType)]| leaves.iter().all(|leaf| leaf.2 == LlType::Int(8));
            if !src_leaves.is_empty() && !dst_leaves.is_empty() && bytes(&dst_leaves) && !bytes(&src_leaves) {
                return self.emit_leaves_as_bytes(
                    (dst_base, dst_storage, dst_start),
                    (src_base, src_storage, src_start),
                    &dst_leaves,
                    &src_leaves,
                    instructions,
                );
            }
            if dst_leaves.is_empty() {
                // A range of padding on both sides has nothing to copy.
                return Ok(src_leaves.is_empty());
            }
            let table = src_storage == StorageClass::Private && src.ty == LlType::Ptr(2);
            let mut remaining = src_leaves.as_slice();
            let mut deferred_stores = Vec::new();
            for (dst_off, dst_path, dst_ty) in &dst_leaves {
                let offset = dst_off - dst_start;
                if remaining.first().is_none_or(|(at, _, _)| at - src_start > offset) {
                    // An explicit byte in the destination can be implicit padding in the table.
                    if !table || *dst_ty != LlType::Int(8) {
                        return Ok(false);
                    }
                    let ptr = self.emit_leaf_chain(dst_base, dst_storage, dst_path, dst_ty, instructions)?;
                    let zero = self.const_null(dst_ty)?;
                    instructions.push(Self::inst(Op::Store, None, None, vec![Operand::IdRef(ptr), Operand::IdRef(zero)]));
                    continue;
                }
                let Some(((src_off, src_path, src_ty), rest)) = remaining.split_first() else { return Ok(false) };
                remaining = rest;
                if src_off - src_start != offset
                    || self.raw_type_size_align(dst_ty)?.0 != self.raw_type_size_align(src_ty)?.0
                {
                    return Ok(false);
                }
                let src_ptr =
                    self.emit_leaf_chain(src_base, src_storage, src_path, src_ty, instructions)?;
                let dst_ptr =
                    self.emit_leaf_chain(dst_base, dst_storage, dst_path, dst_ty, instructions)?;
                let src_ty_id = self.type_id(src_ty)?;
                let mut value = self.fresh();
                instructions.push(Self::inst(
                    Op::Load,
                    Some(src_ty_id),
                    Some(value),
                    vec![Operand::IdRef(src_ptr)],
                ));
                if dst_ty != src_ty {
                    let dst_ty_id = self.type_id(dst_ty)?;
                    let cast = self.fresh();
                    instructions.push(Self::inst(
                        Op::Bitcast,
                        Some(dst_ty_id),
                        Some(cast),
                        vec![Operand::IdRef(value)],
                    ));
                    value = cast;
                }
                let store = Self::inst(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(dst_ptr), Operand::IdRef(value)],
                );
                if moving {
                    deferred_stores.push(store);
                } else {
                    instructions.push(store);
                }
            }
            instructions.extend(deferred_stores);
            Ok(remaining.is_empty())
        })
    }

    pub(super) fn leaf_memcpy_side(
        &mut self,
        ptr: &TypedValue,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<(Word, StorageClass, LlType, u64)>, String> {
        let LlType::Ptr(addrspace) = self.resolve_type(&ptr.ty)? else {
            return Ok(None);
        };
        if let Some(pointee) = self.pointer_pointee_for_value(&ptr.value)? {
            let pointee = function_storage_local_type(&self.resolve_type(&pointee)?);
            let (size, _) = self.raw_type_size_align(&pointee)?;
            if matches!(
                pointee,
                LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(..) | LlType::Vector(..)
            ) && len <= size
            {
                let storage = self.pointer_storage_for(&ptr.value, addrspace)?;
                let base = self.value_id(&ptr.value, &ptr.ty)?;
                return Ok(Some((base, storage, pointee, 0)));
            }
        }
        let LlValue::Local(name) = &ptr.value else {
            return Ok(None);
        };
        let Some(provenance) = self.gep_provenance.get(name).cloned() else {
            return Ok(None);
        };
        let storage = self.pointer_storage_for(&ptr.value, provenance.addrspace)?;
        let local = matches!(storage, StorageClass::Function | StorageClass::Private | StorageClass::Workgroup);
        let root_is_param = self.current_parameter_types.contains_key(&provenance.root);
        let workgroup_param = storage == StorageClass::Workgroup && root_is_param;
        if local && (provenance.root_indices.is_some()
            || (!workgroup_param && const_index(provenance.indices.first()) != Some(0)))
        {
            return Ok(None);
        }
        // The smallest object around the pointer that holds the whole range. An index past the end of an array or a
        // vector names the padding after it, and no access chain can go through it.
        let mut start = 0u64;
        let mut found = None;
        for depth in (1..provenance.indices.len()).rev() {
            let Some(index) = const_index_i64(&provenance.indices[depth]).and_then(|i| u64::try_from(i).ok()) else {
                if found.is_some() {
                    break;
                }
                return Ok(None);
            };
            let parent = self.resolve_type(&gep_pointee(&provenance.source_ty, &provenance.indices[..depth])?)?;
            let relative = match &parent {
                LlType::Struct(fields) | LlType::PackedStruct(fields) if (index as usize) < fields.len() => {
                    self.raw_struct_member_layout(fields, index, matches!(parent, LlType::PackedStruct(_)))?.0
                }
                LlType::Array(elem, count) | LlType::Vector(elem, count) => {
                    if index >= u64::from(*count) {
                        found = None;
                    }
                    let (size, align) = self.raw_type_size_align(elem)?;
                    index.saturating_mul(round_up_u64(size, align))
                }
                _ => return Ok(None),
            };
            start = start.checked_add(relative).ok_or("native emitter: aggregate offset overflow")?;
            let size = self.raw_type_size_align(&parent)?.0;
            if found.is_none() && start <= size && len <= size - start {
                found = Some((depth, parent, start));
            }
        }
        let Some((depth, parent, start)) = found else {
            return Ok(None);
        };
        let parent_indices = &provenance.indices[..depth];
        let indices = if workgroup_param {
            parent_indices.to_vec()
        } else {
            gep_spirv_indices(parent_indices)?
        };
        if indices.is_empty() {
            return Ok(Some((provenance.root, storage, parent, start)));
        }
        let ptr_ty = self.ptr_type_id(storage, &function_storage_local_type(&parent))?;
        let result = self.fresh();
        let mut ops = vec![Operand::IdRef(provenance.root)];
        for idx in indices {
            ops.push(Operand::IdRef(self.value_id(&idx.value, &idx.ty)?));
        }
        instructions.push(Self::inst(
            if root_is_param
                || provenance.root_is_indexed_container
                || self.is_indexed_container_root(provenance.root, None)
                || !ptr_access_chain_allowed_storage(storage)
            {
                Op::InBoundsAccessChain
            } else {
                Op::PtrAccessChain
            },
            Some(ptr_ty),
            Some(result),
            ops,
        ));
        self.note_record_step(result, provenance.root, &provenance.source_ty, parent_indices)?;
        Ok(Some((result, storage, parent, start)))
    }

    pub(in crate::native::emitter) fn collect_memcpy_leaves(
        &self,
        ty: &LlType,
        at: u64,
        lo: u64,
        hi: u64,
        path: &mut Vec<u32>,
        out: &mut Vec<(u64, Vec<u32>, LlType)>,
    ) -> Result<bool, String> {
        self.collect_range_leaves(ty, at, lo, hi, path, out, false)
    }

    pub(super) fn collect_range_leaves(
        &self,
        ty: &LlType,
        at: u64,
        lo: u64,
        hi: u64,
        path: &mut Vec<u32>,
        out: &mut Vec<(u64, Vec<u32>, LlType)>,
        allow_partial: bool,
    ) -> Result<bool, String> {
        let ty = self.resolve_type(ty)?;
        let (size, _) = self.raw_type_size_align(&ty)?;
        if size == 0 || at + size <= lo || at >= hi {
            return Ok(true);
        }
        match &ty {
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                for index in 0..fields.len() {
                    let (off, field) = self.raw_struct_member_layout(fields, index as u64, matches!(ty, LlType::PackedStruct(_)))?;
                    path.push(index as u32);
                    let ok = self.collect_range_leaves(&field, at + off, lo, hi, path, out, allow_partial)?;
                    path.pop();
                    if !ok {
                        return Ok(false);
                    }
                }
                Ok(true)
            }
            LlType::Array(elem, count) | LlType::Vector(elem, count) => {
                let (elem_size, elem_align) = self.raw_type_size_align(elem)?;
                let stride = round_up_u64(elem_size, elem_align);
                if stride == 0 {
                    return Ok(false);
                }
                for index in 0..*count {
                    let elem_at = at + stride * u64::from(index);
                    if elem_at >= hi {
                        break;
                    }
                    path.push(index);
                    let ok = self.collect_range_leaves(elem, elem_at, lo, hi, path, out, allow_partial)?;
                    path.pop();
                    if !ok {
                        return Ok(false);
                    }
                }
                Ok(true)
            }
            LlType::Int(8 | 16 | 32 | 64) | LlType::Float | LlType::Half => {
                if (!allow_partial && (at < lo || at + size > hi)) || out.len() >= MAX_MEMCPY_LEAVES {
                    return Ok(false);
                }
                out.push((at, path.clone(), ty.clone()));
                Ok(true)
            }
            _ => Ok(false),
        }
    }

    pub(super) fn emit_leaf_chain(
        &mut self,
        base: Word,
        storage: StorageClass,
        path: &[u32],
        leaf: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let ptr_ty = self.ptr_type_id(storage, leaf)?;
        let mut ops = vec![Operand::IdRef(base)];
        for index in path {
            ops.push(Operand::IdRef(self.const_uint(*index)?));
        }
        let result = self.fresh();
        instructions.push(Self::inst(
            Op::InBoundsAccessChain,
            Some(ptr_ty),
            Some(result),
            ops,
        ));
        Ok(result)
    }

    /// An integer load that spans members of a record: the live bytes, member by member, padding as zero.
    pub(in crate::native::emitter) fn emit_record_as_integer(
        &mut self,
        result: Word,
        bits: u32,
        ptr: &TypedValue,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if self.is_placeholder_pointer(&ptr.value) {
            return Ok(false);
        }
        let len = u64::from(bits / 8);
        staged_emit(instructions, |out| {
            let Some((base, storage, ty, start)) = self.leaf_memcpy_side(ptr, len, out)? else {
                return Ok(false);
            };
            let mut leaves = Vec::new();
            if storage == StorageClass::PhysicalStorageBuffer
                || !matches!(ty, LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(..))
                || !self.collect_memcpy_leaves(&ty, 0, start, start + len, &mut Vec::new(), &mut leaves)?
                || leaves.is_empty()
            {
                return Ok(false);
            }
            let wide = self.type_id(&LlType::Int(bits))?;
            let mut total = None;
            let count = leaves.len();
            for (index, (offset, path, leaf)) in leaves.into_iter().enumerate() {
                let size = self.raw_type_size_align(&leaf)?.0;
                let pointer = self.emit_leaf_chain(base, storage, &path, &leaf, out)?;
                let leaf_ty = self.type_id(&leaf)?;
                let mut value = self.fresh();
                out.push(Self::inst(Op::Load, Some(leaf_ty), Some(value), vec![Operand::IdRef(pointer)]));
                let integer = LlType::Int(size as u32 * 8);
                if leaf != integer {
                    let cast = self.fresh();
                    let ty = self.type_id(&integer)?;
                    out.push(Self::inst(Op::Bitcast, Some(ty), Some(cast), vec![Operand::IdRef(value)]));
                    value = cast;
                }
                let last = index + 1 == count;
                if size * 8 != u64::from(bits) {
                    let widened = if last && total.is_none() && offset == start { result } else { self.fresh() };
                    out.push(Self::inst(Op::UConvert, Some(wide), Some(widened), vec![Operand::IdRef(value)]));
                    value = widened;
                }
                if offset != start {
                    let shift = self.const_uint(((offset - start) * 8) as u32)?;
                    let shifted = self.fresh();
                    out.push(Self::inst(
                        Op::ShiftLeftLogical, Some(wide), Some(shifted),
                        vec![Operand::IdRef(value), Operand::IdRef(shift)],
                    ));
                    value = shifted;
                }
                total = Some(match total {
                    Some(low) => {
                        let merged = self.fresh();
                        out.push(Self::inst(
                            Op::BitwiseOr, Some(wide), Some(merged),
                            vec![Operand::IdRef(low), Operand::IdRef(value)],
                        ));
                        merged
                    }
                    None => value,
                });
            }
            let Some(total) = total else { return Ok(false) };
            if total != result {
                out.push(Self::inst(Op::CopyObject, Some(wide), Some(result), vec![Operand::IdRef(total)]));
            }
            Ok(true)
        })
    }

    pub(in crate::native::emitter) fn emit_prefix_struct_memcpy(
        &mut self,
        dst: Word,
        src: Word,
        dst_storage: StorageClass,
        src_storage: StorageClass,
        dst_fields: &[LlType],
        src_fields: &[LlType],
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        staged_emit(instructions, |instructions| {
            let mut copied_any = false;
            for index in 0..src_fields.len() {
                let (dst_offset, dst_field) = self.raw_struct_member(dst_fields, index as u64)?;
                let (src_offset, src_field) = self.raw_struct_member(src_fields, index as u64)?;
                if dst_offset != src_offset {
                    return Ok(false);
                }
                let offset = src_offset;
                if offset >= len {
                    break;
                }
                let dst_field = function_storage_local_type(&dst_field);
                let src_field = function_storage_local_type(&src_field);
                let (field_size, _) = self.raw_type_size_align(&src_field)?;
                if field_size == 0 {
                    continue;
                }
                if offset + field_size > len {
                    return Ok(false);
                }

                let index_id = self.const_uint(index as u32)?;
                let dst_ptr_ty = self.ptr_type_id(dst_storage, &dst_field)?;
                let dst_field = self.fresh();
                instructions.push(Self::inst(
                    Op::InBoundsAccessChain,
                    Some(dst_ptr_ty),
                    Some(dst_field),
                    vec![Operand::IdRef(dst), Operand::IdRef(index_id)],
                ));
                let src_ptr_ty = self.ptr_type_id(src_storage, &src_field)?;
                let src_field = self.fresh();
                instructions.push(Self::inst(
                    Op::InBoundsAccessChain,
                    Some(src_ptr_ty),
                    Some(src_field),
                    vec![Operand::IdRef(src), Operand::IdRef(index_id)],
                ));
                if !self.emit_aggregate_memcpy(
                    dst_field,
                    src_field,
                    dst_storage,
                    src_storage,
                    &dst_fields[index],
                    &src_fields[index],
                    field_size,
                    instructions,
                )? {
                    return Ok(false);
                }
                copied_any = true;
            }
            Ok(copied_any)
        })
    }

    pub(in crate::native::emitter) fn emit_prefix_array_memcpy(
        &mut self,
        dst: Word,
        src: Word,
        dst_storage: StorageClass,
        src_storage: StorageClass,
        dst_elem: &LlType,
        src_elem: &LlType,
        count: u32,
        len: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        staged_emit(instructions, |instructions| {
            let dst_elem = function_storage_local_type(dst_elem);
            let src_elem = function_storage_local_type(src_elem);
            let (elem_size, elem_align) = self.raw_type_size_align(&src_elem)?;
            let stride = round_up_u64(elem_size, elem_align);
            let mut copied_any = false;
            for index in 0..count {
                let offset = stride * u64::from(index);
                if offset >= len {
                    break;
                }
                if offset + elem_size > len {
                    return Ok(false);
                }

                let index_id = self.const_uint(index)?;
                let dst_ptr_ty = self.ptr_type_id(dst_storage, &dst_elem)?;
                let dst_element = self.fresh();
                instructions.push(Self::inst(
                    Op::InBoundsAccessChain,
                    Some(dst_ptr_ty),
                    Some(dst_element),
                    vec![Operand::IdRef(dst), Operand::IdRef(index_id)],
                ));
                let src_ptr_ty = self.ptr_type_id(src_storage, &src_elem)?;
                let src_element = self.fresh();
                instructions.push(Self::inst(
                    Op::InBoundsAccessChain,
                    Some(src_ptr_ty),
                    Some(src_element),
                    vec![Operand::IdRef(src), Operand::IdRef(index_id)],
                ));
                if !self.emit_aggregate_memcpy(
                    dst_element,
                    src_element,
                    dst_storage,
                    src_storage,
                    &dst_elem,
                    &src_elem,
                    elem_size,
                    instructions,
                )? {
                    return Ok(false);
                }
                copied_any = true;
            }
            Ok(copied_any)
        })
    }
}

use super::*;

impl RawBufferOffset {
    fn add_index(&mut self, index: &TypedValue, stride: u64) {
        let stride = stride as i64;
        if let Some(value) = const_index_i64(index) {
            // Match the sign extension used for runtime GEP indices.
            let value = match index.ty {
                LlType::Int(bits @ 1..=63) => (value << (64 - bits)) >> (64 - bits),
                _ => value,
            };
            self.const_off = self.const_off.wrapping_add(value.wrapping_mul(stride));
        } else {
            self.dyn_terms.push((index.clone(), stride));
        }
    }
}

impl Emitter {
    // Keep these extra divisibility proofs out of raw-buffer word/byte address selection.
    fn buffer_index_alignment(&self, value: &LlValue) -> u64 {
        if let LlValue::Local(name) = value {
            if let Some(&align) = self.buffer_index_alignments.get(name) {
                return align;
            }
        }
        self.int_value_alignment(value)
    }

    pub(in crate::native::emitter) fn record_buffer_index_alignment(
        &mut self,
        inst: &crate::native::tir::TirInst,
        last_store: Option<&(TypedValue, TypedValue)>,
    ) {
        let (Some(name), Some(LlType::Int(8 | 16 | 32 | 64))) = (&inst.result, &inst.result_ty)
        else { return };
        let alignment = |op: &crate::native::tir::TirOperand| {
            op.as_typed_value().map_or(1, |v| self.buffer_index_alignment(&v.value))
        };
        let align = match (inst.opcode.as_str(), inst.operands.as_slice()) {
            ("and", [a, b]) => alignment(a).max(alignment(b)),
            ("add" | "sub", [a, b]) => add_int_alignment(alignment(a), alignment(b)),
            ("sext" | "zext", [src]) => alignment(src),
            ("load", _) => {
                // Only loads may intervene between the store and this exact local reload.
                let (Some(load), Some((object, ptr))) = (inst.load().as_deref(), last_store)
                else { return };
                if ptr.ty != LlType::Ptr(0) || ptr != &load.ptr || object.ty != load.result_ty {
                    return;
                }
                self.buffer_index_alignment(&object.value)
            }
            _ => return,
        };
        if align > 1 {
            self.buffer_index_alignments.insert(name.clone(), align);
        }
    }

    pub(in crate::native::emitter) fn buffer_element_index(
        &mut self,
        name: &str,
        index: &TypedValue,
        stride: u64,
        unit: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<TypedValue, String> {
        if stride == 0 || unit == 0 {
            return Err(format!("native emitter: zero-sized buffer GEP at {name}"));
        }
        if stride.is_multiple_of(unit) {
            let scale = u32::try_from(stride / unit)
                .map_err(|_| format!("native emitter: GEP {name} stride exceeds u32"))?;
            return self.scale_gep_index(index, scale, name, instructions);
        }
        let divisor = unit / stride;
        if !unit.is_multiple_of(stride) || !divisor.is_power_of_two() {
            return Err(format!("native emitter: GEP {name} cannot express {stride}-byte steps in {unit}-byte elements"));
        }
        let ty = self.resolve_type(&index.ty)?;
        let LlType::Int(bits) = ty else {
            return Err(format!("native emitter: non-integer buffer GEP index at {name}"));
        };
        if !matches!(bits, 8 | 16 | 32 | 64) || divisor.trailing_zeros() >= bits {
            return Err(format!("native emitter: GEP {name} cannot divide i{bits} indices by {divisor}"));
        }
        let constant = match index.value {
            LlValue::Hex(raw) => Some(raw as i64),
            _ => const_index_i64(index),
        };
        if let Some(raw) = constant {
            let value = (raw << (64 - bits)) >> (64 - bits);
            if value % divisor as i64 != 0 {
                return Err(format!("native emitter: GEP {name} index {value} is not a multiple of {divisor}"));
            }
            return Ok(TypedValue { ty, value: LlValue::SignedInt(value / divisor as i64) });
        }
        let align = self.pointer_access_alignments.get(name).copied().unwrap_or(1);
        if self.buffer_index_alignment(&index.value) < divisor
            && (align == 0 || !align.is_multiple_of(unit))
        {
            return Err(format!(
                "native emitter: GEP {name} needs an index divisible by {divisor} or an access aligned to {unit} bytes"
            ));
        }
        // LLVM GEP indices are signed, including backwards steps from a derived pointer.
        let id = self.value_id(&index.value, &ty)?;
        let shift = self.const_int(bits, divisor.trailing_zeros() as u64)?;
        let result = self.fresh();
        instructions.push(Self::inst(
            Op::ShiftRightArithmetic,
            Some(self.type_id(&ty)?),
            Some(result),
            vec![Operand::IdRef(id), Operand::IdRef(shift)],
        ));
        let local = format!("%air.gepidx.{result}");
        self.values.insert(local.clone(), (result, ty.clone()));
        Ok(TypedValue { ty, value: LlValue::Local(local) })
    }

    pub(in crate::native::emitter) fn compose_followup_gep(
        &mut self,
        name: &str,
        prev: &GepProvenance,
        source: &LlType,
        indices: &[TypedValue],
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<Vec<TypedValue>>, String> {
        if let Some(neighbour) = self.neighbour_member_gep(prev, source, indices)? {
            return match neighbour {
                Neighbour::Member(indices) => Ok(Some(indices)),
                Neighbour::Byte(_) => Err("native emitter: cannot compose a partial table member".into()),
            };
        }

        if let Some(indices) = self.compose_zero_wrapper_gep(prev, source, indices, instructions)? {
            return Ok(Some(indices));
        }

        if let Some(indices) =
            self.compose_linear_element_gep(prev, source, indices, instructions)?
        {
            return Ok(Some(indices));
        }

        self.compose_scalar_array_reinterpret_gep(name, prev, source, indices, instructions)
    }

    /// The path of the scalar a constant step away from the one `prev` names, if that is outside the array, vector or
    /// member `prev` ends in: `gep i8, gep(%struct.E, 0, 0, 0), 2` is member 1 of `{ [2 x i8], i8 }`, not element 2.
    pub(in crate::native::emitter) fn neighbour_member_gep(
        &self,
        prev: &GepProvenance,
        source: &LlType,
        indices: &[TypedValue],
    ) -> Result<Option<Neighbour>, String> {
        let ([step], None) = (indices, &prev.root_indices) else { return Ok(None) };
        let Some(mut delta) = const_index_i64(step).filter(|step| *step != 0) else { return Ok(None) };
        if prev.indices.len() < 2 || !matches!(source, LlType::Int(8 | 16 | 32 | 64) | LlType::Float | LlType::Half) {
            return Ok(None);
        }
        let mut record = &prev.source_ty;
        let mut depth_limit = 1;
        while let LlType::Array(elem, _) = record {
            record = elem;
            depth_limit += 1;
        }
        let table = if prev.addrspace == 2 && *source == LlType::Int(8)
            && matches!(record, LlType::Struct(_) | LlType::PackedStruct(_))
            && const_index(prev.indices.first()) == Some(0)
        {
            self.global_values.iter().find_map(|(name, (id, ty))| {
                (*id == prev.root && *ty == LlType::Ptr(2)
                    && self.pointer_pointees.get(name) == Some(&prev.source_ty)).then_some(name)
            })
        } else {
            None
        };
        if let (Some(_), LlType::Int(bits @ 1..=63)) = (table, &step.ty) {
            delta = (delta << (64 - *bits)) >> (64 - *bits);
        }
        let base = gep_pointee(&prev.source_ty, &prev.indices)?;
        if base != *source && !(table.is_some() && matches!(base, LlType::Int(16 | 32 | 64) | LlType::Float | LlType::Half)) {
            return Ok(None);
        }
        let width = self.raw_type_size_align(source)?.0;
        let Some(mut at) = delta.checked_mul(width as i64) else { return Ok(None) };
        // Never change the table row, even when its index is a constant.
        let first = if table.is_some() { depth_limit } else { 1 };
        for depth in (first..prev.indices.len()).rev() {
            let Some(index) = const_index_i64(&prev.indices[depth]).and_then(|index| u64::try_from(index).ok()) else {
                if table.is_some() && (depth + 1 < prev.indices.len() || base != *source) {
                    return Err("native emitter: byte step crosses a dynamic table index".into());
                }
                return Ok(None);
            };
            let parent = self.resolve_type(&gep_pointee(&prev.source_ty, &prev.indices[..depth])?)?;
            let (relative, list) = match &parent {
                LlType::Struct(fields) | LlType::PackedStruct(fields) if (index as usize) < fields.len() => {
                    (self.raw_struct_member_layout(fields, index, matches!(parent, LlType::PackedStruct(_)))?.0, false)
                }
                LlType::Array(elem, len) | LlType::Vector(elem, len) if index < u64::from(*len) => {
                    let (size, align) = self.raw_type_size_align(elem)?;
                    (index * round_up_u64(size, align), true)
                }
                _ => return Ok(None),
            };
            at = at.checked_add_unsigned(relative).ok_or("native emitter: member offset overflow")?;
            let Ok(start) = u64::try_from(at) else { continue };
            if start + width > self.raw_type_size_align(&parent)?.0 {
                continue;
            }
            if list && depth + 1 == prev.indices.len() && table.is_none() {
                return Ok(None);
            }
            let mut leaves = Vec::new();
            let whole = self.collect_memcpy_leaves(&parent, 0, start, start + width, &mut Vec::new(), &mut leaves)?;
            if let Some(name) = table.filter(|_| !whole || leaves.is_empty()) {
                // Only the load tells us how many bytes must fit in one scalar or in padding.
                let parent = LlGep {
                    inbounds: true,
                    source_ty: prev.source_ty.clone(),
                    base: TypedValue { ty: LlType::Ptr(2), value: LlValue::Global(name.clone()) },
                    indices: prev.indices[..depth].to_vec(),
                };
                return Ok(Some(Neighbour::Byte(TableByte { parent, start })));
            }
            if !whole {
                return Ok(None);
            }
            let [(_, path, leaf)] = leaves.as_slice() else { return Ok(None) };
            if leaf != source {
                return Ok(None);
            }
            let mut found = prev.indices[..depth].to_vec();
            found.extend(path.iter().map(|index| TypedValue { ty: LlType::Int(32), value: LlValue::Int(u64::from(*index) as _) }));
            return Ok(Some(Neighbour::Member(found)));
        }
        if table.is_some() {
            return Err("native emitter: byte step leaves the constant table record".into());
        }
        Ok(None)
    }

    pub(in crate::native::emitter) fn compose_zero_wrapper_gep(
        &mut self,
        prev: &GepProvenance,
        source: &LlType,
        indices: &[TypedValue],
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<Vec<TypedValue>>, String> {
        if &prev.source_ty != source || !is_zero_wrapper_source(source) {
            return Ok(None);
        }
        let Some(prev_index) = wrapper_gep_index(&prev.indices) else {
            return Ok(None);
        };
        let Some(next_index) = wrapper_gep_index(indices) else {
            return Ok(None);
        };
        if const_index(Some(next_index)) == Some(0) {
            return Ok(None);
        }
        let combined_index = self.combine_gep_indices(prev_index, next_index, instructions)?;
        let mut combined = prev.indices.clone();
        if let Some(last) = combined.last_mut() {
            *last = combined_index;
        }
        Ok(Some(combined))
    }

    pub(in crate::native::emitter) fn compose_linear_element_gep(
        &mut self,
        prev: &GepProvenance,
        source: &LlType,
        indices: &[TypedValue],
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<Vec<TypedValue>>, String> {
        if indices.is_empty() || prev.indices.is_empty() {
            return Ok(None);
        }
        if gep_pointee(&prev.source_ty, &prev.indices)? != *source {
            return Ok(None);
        }
        if !gep_can_offset_element_pointer(&prev.source_ty, &prev.indices, source) {
            return Ok(None);
        }

        let mut combined = prev.indices.clone();
        if let Some(last) = combined.last_mut() {
            *last = self.combine_gep_indices(last, &indices[0], instructions)?;
        }
        combined.extend(indices.iter().skip(1).cloned());
        Ok(Some(combined))
    }

    pub(in crate::native::emitter) fn compose_scalar_array_reinterpret_gep(
        &mut self,
        name: &str,
        prev: &GepProvenance,
        source: &LlType,
        indices: &[TypedValue],
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<Vec<TypedValue>>, String> {
        if indices.is_empty() || indices.len() > 2 || prev.indices.len() != 2 {
            return Ok(None);
        }
        let prev_source = self.resolve_type(&prev.source_ty)?;
        let source = self.resolve_type(source)?;
        if !types_compatible(&prev_source, &source) {
            return Ok(None);
        }
        let LlType::Array(elem, len) = source else {
            return Ok(None);
        };
        if len == 0 {
            return Ok(None);
        }
        let elem = self.resolve_type(&elem)?;
        if matches!(
            elem,
            LlType::Array(_, _) | LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Vector(_, _) | LlType::Ptr(_)
        ) {
            return Ok(None);
        }
        let prev_pointee = self.resolve_type(&gep_pointee(&prev.source_ty, &prev.indices)?)?;
        if !types_compatible(&prev_pointee, &elem) {
            return Ok(None);
        }

        let mut combined = prev.indices.clone();
        let mut linear = combined
            .pop()
            .expect("prev.indices length checked above for scalar array reinterpret GEP");
        let scaled_object = self.scale_gep_index(&indices[0], len, name, instructions)?;
        linear = self.combine_gep_indices(&linear, &scaled_object, instructions)?;
        if let Some(member) = indices.get(1) {
            linear = self.combine_gep_indices(&linear, member, instructions)?;
        }
        combined.push(linear);
        Ok(Some(combined))
    }

    pub(in crate::native::emitter) fn combine_gep_indices(
        &mut self,
        lhs: &TypedValue,
        rhs: &TypedValue,
        instructions: &mut Vec<Instruction>,
    ) -> Result<TypedValue, String> {
        match (const_index(Some(lhs)), const_index(Some(rhs))) {
            (Some(a), Some(b)) => {
                let mut out = lhs.clone();
                out.value = LlValue::Int(u64::from(a) + u64::from(b));
                return Ok(out);
            }
            (_, Some(0)) => return Ok(lhs.clone()),
            (Some(0), _) => return Ok(rhs.clone()),
            _ => {}
        }

        let lhs_ty = self.resolve_type(&lhs.ty)?;
        let rhs_ty = self.resolve_type(&rhs.ty)?;
        let (LlType::Int(lhs_bits), LlType::Int(rhs_bits)) = (&lhs_ty, &rhs_ty) else {
            return Err(format!(
                "native emitter: cannot compose GEP indices with types {lhs_ty:?} and {rhs_ty:?}"
            ));
        };
        let result_bits = (*lhs_bits).max(*rhs_bits);
        let result_ty = LlType::Int(result_bits);
        let result_type = self.type_id(&result_ty)?;
        let lhs_original = self.value_id(&lhs.value, &lhs.ty)?;
        let rhs_original = self.value_id(&rhs.value, &rhs.ty)?;
        let mut widen = |id, bits| {
            if bits == result_bits {
                return id;
            }
            let widened = self.fresh();
            instructions.push(Self::inst(
                Op::SConvert,
                Some(result_type),
                Some(widened),
                vec![Operand::IdRef(id)],
            ));
            widened
        };
        let lhs_id = widen(lhs_original, *lhs_bits);
        let rhs_id = widen(rhs_original, *rhs_bits);
        let result = self.fresh();
        instructions.push(Self::inst(
            Op::IAdd,
            Some(result_type),
            Some(result),
            vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
        ));
        let name = format!("%air.gepidx.{result}");
        self.values
            .insert(name.clone(), (result, result_ty.clone()));
        self.record_int_alignment(
            &name,
            &result_ty,
            add_int_alignment(
                self.int_value_alignment(&lhs.value),
                self.int_value_alignment(&rhs.value),
            ),
        );
        Ok(TypedValue {
            ty: result_ty,
            value: LlValue::Local(name),
        })
    }

    /// LLVM may step past the end of an inner vector or row: `[4 x <4 x float>], 0, 0, i` walks the whole array.
    /// SPIR-V may not, so move whole rows from the inner index to the outer one. A struct with one member
    /// (`metal::array`) is stepped over. In thread and threadgroup memory (`memory`) an index into an array row at
    /// a run-time outer index is carried too, unless it is known to stay in the row.
    pub(in crate::native::emitter) fn carry_inner_index_overflow(
        &mut self,
        source: &LlType,
        indices: &[TypedValue],
        memory: bool,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Vec<TypedValue>, String> {
        let mut out = indices.to_vec();
        // levels[i] is the type that index i + 1 selects from
        let mut levels = vec![self.resolve_type(source)?];
        for index in indices.iter().skip(1) {
            let next = match levels.last().expect("starts with one level") {
                LlType::Array(elem, _) | LlType::Vector(elem, _) => elem.as_ref().clone(),
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let Some(field) = const_index(Some(index)).and_then(|i| fields.get(i as usize)) else {
                        return Ok(out);
                    };
                    field.clone()
                }
                _ => return Ok(out),
            };
            levels.push(self.resolve_type(&next)?);
        }
        for i in (2..indices.len()).rev() {
            let mut outer_at = i - 1;
            while outer_at > 1 && matches!(&levels[outer_at - 1],
                LlType::Struct(fields) | LlType::PackedStruct(fields) if fields.len() == 1)
            {
                outer_at -= 1;
            }
            if !matches!(levels[outer_at - 1], LlType::Array(..)) {
                continue;
            }
            let row = match &levels[i - 1] {
                LlType::Vector(elem, lanes) => {
                    let (elem_size, _) = self.raw_type_size_align(&self.resolve_type(elem)?)?;
                    let (size, align) = self.raw_type_size_align(&levels[i - 1])?;
                    if elem_size == 0 || elem_size * u64::from(*lanes) > size {
                        continue; // packed bits
                    }
                    round_up_u64(size, align) / elem_size
                }
                // In a buffer `m[i][j]` names a row at run time and stays in it; a constant row is what is left of `&m[0][0]`.
                LlType::Array(_, len) if memory || const_index(Some(&indices[outer_at])).is_some() => u64::from(*len),
                _ => continue,
            };
            if row == 0 || self.index_stays_below(&out[i], row) {
                continue;
            }
            if let (Some(outer), Some(inner)) = (const_index(Some(&out[outer_at])), const_index(Some(&out[i]))) {
                out[outer_at].value = LlValue::Int(u64::from(outer) + u64::from(inner) / row);
                out[i].value = LlValue::Int(u64::from(inner) % row);
                continue;
            }
            if row.is_power_of_two() {
                let whole = self.index_op(Op::ShiftRightArithmetic, &out[i], u64::from(row.trailing_zeros()), instructions)?;
                out[i] = self.index_op(Op::BitwiseAnd, &out[i], row - 1, instructions)?;
                out[outer_at] = self.combine_gep_indices(&out[outer_at], &whole, instructions)?;
            } else {
                let scale = u32::try_from(row).map_err(|_| "native emitter: array row exceeds u32")?;
                let start = self.scale_gep_index(&out[outer_at], scale, "row", instructions)?;
                let flat = self.combine_gep_indices(&start, &out[i], instructions)?;
                // The sum can be negative (`p[-1]`): divide it shifted up by whole rows.
                if !matches!(self.resolve_type(&flat.ty)?, LlType::Int(32 | 64)) {
                    return Err("native emitter: narrow index leaves an array row".into());
                }
                let bias = (1u64 << 30) / row;
                let shift = TypedValue {
                    ty: LlType::Int(32),
                    value: LlValue::Int(u64::from(u32::try_from(bias * row).map_err(|_| "native emitter: array row exceeds u32")?)),
                };
                let flat = self.combine_gep_indices(&flat, &shift, instructions)?;
                let whole = self.index_op(Op::UDiv, &flat, row, instructions)?;
                out[outer_at] = self.index_op(Op::ISub, &whole, bias, instructions)?;
                out[i] = self.index_op(Op::UMod, &flat, row, instructions)?;
            }
        }
        Ok(out)
    }

    /// `gep [4 x %S], ptr %a, 1, 2, 0` where `%a` is declared as records (the metadata of a buffer names the record, not
    /// the row): record 6, member 0. Left as it is, 1 and 2 would be read as a record and its member.
    pub(in crate::native::emitter) fn gep_from_row_of_records(
        &mut self, name: &str, gep: &LlGep, instructions: &mut Vec<Instruction>,
    ) -> Result<Option<LlGep>, String> {
        let mut source = self.resolve_type(&gep.source_ty)?;
        if !matches!(source, LlType::Array(..)) || !matches!(self.resolve_type(&gep.base.ty)?, LlType::Ptr(1 | 2)) {
            return Ok(None);
        }
        let Some(record) = self.pointer_pointee_for_value(&gep.base.value)? else {
            return Ok(None);
        };
        let record = self.resolve_type(&record)?;
        let mut rows = Vec::new();
        while let LlType::Array(row, count) = &source {
            rows.push(*count);
            source = self.resolve_type(row)?;
        }
        if !matches!(record, LlType::Struct(_) | LlType::PackedStruct(_)) || !types_compatible(&record, &source) {
            return Ok(None);
        }
        let Some(mut number) = gep.indices.first().cloned() else {
            return Ok(None);
        };
        for (depth, count) in rows.iter().enumerate() {
            number = self.scale_gep_index(&number, *count, name, instructions)?;
            if let Some(index) = gep.indices.get(depth + 1) {
                number = self.combine_gep_indices(&number, index, instructions)?;
            }
        }
        let mut indices = vec![number];
        indices.extend(gep.indices.iter().skip(rows.len() + 1).cloned());
        Ok(Some(LlGep { source_ty: record, indices, ..gep.clone() }))
    }

    /// To be called for every chain made of `gep_spirv_indices(indices)`, which leaves out a leading 0: without the note
    /// nothing later can tell `[1, 4]` of `a[1].m4` from that of `a[0].m1[4]`, or `[1, 2, 0]` of `rows[1][2].m0` from that of
    /// `rows[0][1].m2[0]`.
    pub(in crate::native::emitter) fn note_record_step(
        &mut self, chain: Word, root: Word, source_ty: &LlType, indices: &[TypedValue],
    ) -> Result<(), String> {
        let mut record = self.resolve_type(source_ty)?;
        if const_index(indices.first()) == Some(0) || self.starts_at_array_element(root, &record) {
            return Ok(());
        }
        while let LlType::Array(row, _) = &record {
            record = self.resolve_type(row)?;
        }
        if matches!(record, LlType::Struct(_) | LlType::PackedStruct(_)) {
            self.emit_sidecar.record_steps.insert(chain);
        }
        Ok(())
    }

    /// The chain indices of a pointer that a phi or a select chose by index: a walk may have left its row.
    pub(in crate::native::emitter) fn merged_chain_indices(
        &mut self, provenance: &GepProvenance, storage: StorageClass, instructions: &mut Vec<Instruction>,
    ) -> Result<Vec<TypedValue>, String> {
        let memory = matches!(storage, StorageClass::Function | StorageClass::Private | StorageClass::Workgroup);
        if !memory {
            return gep_spirv_indices(&provenance.indices);
        }
        gep_spirv_indices(&self.carry_inner_index_overflow(&provenance.source_ty, &provenance.indices, true, instructions)?)
    }

    fn index_stays_below(&self, index: &TypedValue, limit: u64) -> bool {
        match &index.value {
            LlValue::Local(name) => self.index_bounds.get(name).is_some_and(|max| *max < limit),
            _ => const_index(Some(index)).is_some_and(|value| u64::from(value) < limit),
        }
    }

    /// `gep [4 x float], @grid, 0, i` on `[4 x [4 x float]]` leaves out the leading zeros of the variable's own
    /// type. Put them back, so the index that leaves its row has an outer index to be carried into, and `gep [2 x i8],
    /// ptr %l, 0, 1` on `{[2 x i8], i8, float}` names the second byte, not the second member.
    pub(in crate::native::emitter) fn gep_from_variable_type(&self, gep: &LlGep) -> Result<Option<LlGep>, String> {
        if gep.indices.len() < 2 || !matches!(self.resolve_type(&gep.base.ty)?, LlType::Ptr(0 | 3)) {
            return Ok(None);
        }
        let source = self.resolve_type(&gep.source_ty)?;
        if !matches!(source, LlType::Array(..) | LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Vector(..))
            || self.ir.type_contains_pointer(&source) {
            return Ok(None);
        }
        let Some(pointee) = self.pointer_pointee_for_value(&gep.base.value)? else {
            return Ok(None);
        };
        let pointee = self.resolve_type(&pointee)?;
        let mut current = pointee.clone();
        let mut depth = 0;
        let mut first_member = false;
        // `[4 x i32], @t, 0, i` on `[4 x {i32}]`: the rows are the same, each word is the one member of a struct.
        // `[4 x i8], @t, 0, i` on `[2 x [2 x i8]]`: the whole view lies in the rows, the carry moves whole ones out.
        let mut inner = None;
        let (mut rows, mut plain) = (1u64, true);
        while !types_compatible(&current, &source) {
            inner = if gep.indices.len() == 2 { self.wrapped_element_depth(&current, &source, rows)? } else { None };
            if inner.is_some() {
                break;
            }
            first_member = false;
            current = match &current {
                LlType::Array(elem, n) => {
                    rows = rows.saturating_mul(u64::from(*n));
                    self.resolve_type(elem)?
                }
                LlType::Struct(fields) | LlType::PackedStruct(fields) if !fields.is_empty() => {
                    plain = false;
                    first_member = fields.len() > 1;
                    if first_member {
                        rows = 1;
                    }
                    self.resolve_type(&fields[0])?
                }
                // The elements of the view are not those of an array here: `[6 x i32]` on `[3 x {i32, float}]`. An array of
                // bytes is read by byte offset.
                _ if depth > 0 && !(plain && current == LlType::Int(8)) && matches!(source, LlType::Array(..)) && const_index(gep.indices.get(1)).is_none() => {
                    return Err(format!("native emitter: a GEP over {source:?} names another place in {pointee:?}"));
                }
                _ => return Ok(None),
            };
            depth += 1;
        }
        if (depth == 0 && inner.is_none_or(|inner| inner == 0)) || self.ir.type_contains_pointer(&pointee) {
            return Ok(None);
        }
        if first_member && const_index(gep.indices.first()) != Some(0) {
            return Err(format!("native emitter: a step over {source:?} leaves the first member of {pointee:?}"));
        }
        let zero = TypedValue { ty: LlType::Int(32), value: LlValue::Int(0) };
        let mut indices = vec![zero.clone(); depth];
        indices.extend(gep.indices.iter().cloned());
        indices.extend(vec![zero; inner.unwrap_or(0)]);
        let mut out = gep.clone();
        out.source_ty = pointee;
        out.indices = indices;
        Ok(Some(out))
    }

    /// `gep i8, ptr %record, 24` on a local record that holds pointers names the member that starts there. A record without
    /// pointers is read as bytes or integers instead; this one keeps its type, and the 24 would count its members.
    pub(in crate::native::emitter) fn gep_from_record_bytes(&self, gep: &LlGep) -> Result<Option<LlGep>, String> {
        let ([step], LlValue::Local(base)) = (gep.indices.as_slice(), &gep.base.value) else { return Ok(None) };
        let Some(mut at) = const_index_i64(step).and_then(|at| u64::try_from(at).ok()).filter(|at| *at > 0) else {
            return Ok(None);
        };
        if self.resolve_type(&gep.source_ty)? != LlType::Int(8)
            || self.resolve_type(&gep.base.ty)? != LlType::Ptr(0)
            || self.raw_offsets.contains_key(base)
            || self.unmodeled_pointers.contains(base)
            || !matches!(self.pointer_storage_for(&gep.base.value, 0)?, StorageClass::Function | StorageClass::Private)
        {
            return Ok(None);
        }
        let Some(pointee) = self.pointer_pointee_for_value(&gep.base.value)? else { return Ok(None) };
        let pointee = self.resolve_type(&pointee)?;
        if !matches!(pointee, LlType::Struct(_) | LlType::PackedStruct(_)) || !self.ir.type_contains_pointer(&pointee) {
            return Ok(None);
        }
        let mut path = vec![0];
        let mut current = pointee.clone();
        while at > 0 {
            let (index, start, next) = match &current {
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let packed = matches!(current, LlType::PackedStruct(_));
                    let mut found = None;
                    for index in 0..fields.len() as u64 {
                        let (start, field) = self.raw_struct_member_layout(fields, index, packed)?;
                        if start <= at && at < start + self.raw_type_size_align(&field)?.0 {
                            found = Some((index, start, field));
                        }
                    }
                    let Some(found) = found else { return Ok(None) };
                    found
                }
                LlType::Array(elem, _) | LlType::Vector(elem, _) => {
                    let (size, align) = self.raw_type_size_align(elem)?;
                    let stride = round_up_u64(size, align).max(1);
                    (at / stride, at / stride * stride, self.resolve_type(elem)?)
                }
                _ => return Ok(None),
            };
            path.push(index);
            at -= start;
            current = next;
        }
        let mut out = gep.clone();
        out.source_ty = pointee;
        out.indices = path.into_iter().map(|index| TypedValue { ty: LlType::Int(32), value: LlValue::Int(index as _) }).collect();
        Ok(Some(out))
    }

    /// How many one-member structs are around each element of the array or vector `have`, when that is all that makes it
    /// differ from the array `source`. `rows` of `have` lie one after the other.
    fn wrapped_element_depth(&self, have: &LlType, source: &LlType, rows: u64) -> Result<Option<usize>, String> {
        let LlType::Array(want, m) = source else { return Ok(None) };
        let (have, n) = match have {
            LlType::Array(have, n) => (have, u64::from(*n) * rows),
            // three lanes take the room of four
            LlType::Vector(have, 3) => (have, rows * 4 - 1),
            LlType::Vector(have, n) => (have, u64::from(*n) * rows),
            _ => return Ok(None),
        };
        let (mut have, want) = (self.resolve_type(have)?, self.resolve_type(want)?);
        let mut depth = 0;
        while !types_compatible(&have, &want) {
            let (LlType::Struct(fields) | LlType::PackedStruct(fields)) = &have else { return Ok(None) };
            let [field] = fields.as_slice() else { return Ok(None) };
            have = self.resolve_type(field)?;
            depth += 1;
        }
        Ok((u64::from(*m) <= n).then_some(depth))
    }

    fn index_op(
        &mut self,
        op: Op,
        index: &TypedValue,
        rhs: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<TypedValue, String> {
        let ty = self.resolve_type(&index.ty)?;
        let LlType::Int(bits) = ty else {
            return Err(format!("native emitter: GEP index is not an integer: {ty:?}"));
        };
        let operands = vec![
            Operand::IdRef(self.value_id(&index.value, &index.ty)?),
            Operand::IdRef(self.const_int(bits, rhs)?),
        ];
        let result = self.fresh();
        instructions.push(Self::inst(op, Some(self.type_id(&ty)?), Some(result), operands));
        let name = format!("%air.rowidx.{result}");
        self.values.insert(name.clone(), (result, ty.clone()));
        Ok(TypedValue { ty, value: LlValue::Local(name) })
    }

    pub(in crate::native::emitter) fn apply_raw_gep(
        &self,
        mut raw: RawBufferOffset,
        source: &LlType,
        indices: &[TypedValue],
    ) -> Result<RawBufferOffset, String> {
        let mut cur = self.resolve_type(source)?;
        if let Some(first) = indices.first() {
            let (size, align) = self.raw_type_size_align(&cur)?;
            raw.add_index(first, round_up_u64(size, align));
        }

        for index in indices.iter().skip(1) {
            match cur {
                LlType::Struct(ref fields) | LlType::PackedStruct(ref fields) => {
                    let Some(value) = const_index_i64(index) else {
                        raw.unmodelable = true;
                        return Ok(raw);
                    };
                    let (offset, member) = self.raw_struct_member_layout(
                        fields, value as u64, matches!(cur, LlType::PackedStruct(_)),
                    )?;
                    raw.const_off = raw.const_off.wrapping_add(offset as i64);
                    cur = member;
                }
                LlType::Array(ref elem, _) => {
                    let (size, align) = self.raw_type_size_align(elem)?;
                    raw.add_index(index, round_up_u64(size, align));
                    cur = self.resolve_type(elem)?;
                }
                LlType::Vector(ref elem, _) => {
                    let (size, _) = self.raw_type_size_align(elem)?;
                    raw.add_index(index, size);
                    cur = self.resolve_type(elem)?;
                }
                ref other => {
                    return Err(format!(
                        "native emitter: raw GEP through {other:?} is not covered yet"
                    ));
                }
            }
        }
        Ok(raw)
    }
}

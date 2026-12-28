use super::*;
use crate::native::tir::{TirFunction, TirOpcode, TirOperand, TirTerminator};

pub(super) enum LocalAccess<'a> {
    Load(Word),
    Store(&'a TypedValue),
}

struct Bits {
    start: u32,
    width: u32,
    id: Word,
}

impl Emitter {
    pub(super) fn local_memory_type(&self, ptr: &TypedValue, ty: &LlType) -> Result<LlType, String> {
        // Only copy the bits. Integer arithmetic still goes through resolve_type.
        if *ty == LlType::Int(128) && self.is_typed_local(ptr)? {
            return Ok(LlType::Vector(Box::new(LlType::Int(64)), 2));
        }
        self.resolve_type(ty)
    }

    // A thread pointer parameter is Private here; a later pass makes it Function.
    fn is_thread_memory(&self, ptr: &TypedValue) -> Result<bool, String> {
        Ok(matches!(ptr.ty, LlType::Ptr(0))
            && matches!(self.pointer_storage_for(&ptr.value, 0)?,
                StorageClass::Function | StorageClass::Private))
    }

    fn is_constant_table(&self, ptr: &TypedValue) -> Result<bool, String> {
        Ok(matches!(ptr.ty, LlType::Ptr(2)) && self.pointer_storage_for(&ptr.value, 2)? == StorageClass::Private)
    }

    // Member accesses are not atomic: keep refusing when the module has threadgroup atomics.
    fn is_plain_threadgroup(&self, ptr: &TypedValue) -> Result<bool, String> {
        Ok(matches!(ptr.ty, LlType::Ptr(3))
            && self.pointer_storage_for(&ptr.value, 3)? == StorageClass::Workgroup
            && !self.ir.declarations.iter().any(|d| d.name.starts_with("air.atomic.local.")))
    }

    /// The padding of a struct holds nothing, that of a union's first member can belong to another member:
    /// `union { ulong a; struct { char b; ulong c; } d; }` is `{ { i8, i64 } }`. Names are resolved away here, so a union
    /// is known by its type. True when the pointer leads through one, or `object` holds one.
    pub(super) fn touches_padded_union(&self, ptr: &TypedValue, object: &LlType) -> Result<bool, String> {
        let mut unions = Vec::new();
        for (name, ty) in &self.ir.types {
            if !name.trim_start_matches(['%', '"']).starts_with("union.") {
                continue;
            }
            let Ok(ty) = self.resolve_type(ty) else { continue };
            let Ok((size, _)) = self.raw_type_size_align(&ty) else { continue };
            let mut leaves = Vec::new();
            let known = self.collect_range_leaves(&ty, 0, 0, size, &mut Vec::new(), &mut leaves, true)?;
            if !known || self.leaf_bytes(&leaves)? < size {
                unions.push(ty);
            }
        }
        fn holds(ty: &LlType, unions: &[LlType]) -> bool {
            unions.contains(ty) || match ty {
                LlType::Struct(fields) | LlType::PackedStruct(fields) => fields.iter().any(|ty| holds(ty, unions)),
                LlType::Array(elem, _) => holds(elem, unions),
                _ => false,
            }
        }
        if unions.is_empty() || holds(object, &unions) {
            return Ok(!unions.is_empty());
        }
        let LlValue::Local(name) = &ptr.value else { return Ok(false) };
        let Some(gep) = self.gep_provenance.get(name) else { return Ok(false) };
        for depth in 1..=gep.indices.len() {
            if unions.contains(&self.resolve_type(&gep_pointee(&gep.source_ty, &gep.indices[..depth])?)?) {
                return Ok(true);
            }
        }
        Ok(false)
    }

    /// The loads whose value is looked at and the stores of a value that no load gave: under those, the padding of a
    /// record can hold data (`*(thread ulong *)&record`). A load that only feeds stores copies the record, and a
    /// `trunc` looks at the low bytes alone (the first member of a record that clang passes as one number).
    pub(in crate::native::emitter) fn note_padding_data_sites(&mut self, tir: &TirFunction) {
        let insts = || tir.blocks.iter().enumerate().flat_map(|(block, body)| {
            body.insts.iter().enumerate().map(move |(index, inst)| ((block, index), inst))
        });
        let mut copies = HashSet::default();
        let mut looked_at = HashSet::default();
        let mut low_bytes: HashMap<String, u64> = HashMap::default();
        let mut merges = Vec::new();
        for (_, inst) in insts() {
            let Some(result) = inst.result.as_deref() else {
                if inst.store().is_none() {
                    inst.visit_uses(|name| { looked_at.insert(name.to_string()); });
                }
                continue;
            };
            let incoming: Vec<&LlValue> = match (inst.phi_values(), inst.select_arms().as_deref()) {
                (Some(values), _) => values.collect(),
                (None, Some((yes, no))) => vec![&yes.value, &no.value],
                _ => {
                    if inst.opcode == TirOpcode::Load {
                        copies.insert(result.to_string());
                    }
                    match (&inst.opcode, inst.operands.first(), &inst.result_ty) {
                        (&TirOpcode::Trunc, Some(TirOperand::Value { name, .. }), Some(LlType::Int(bits))) => {
                            let bytes = low_bytes.entry(name.clone()).or_insert(0);
                            *bytes = (*bytes).max(u64::from(bits.div_ceil(8)));
                        }
                        _ => inst.visit_uses(|name| { looked_at.insert(name.to_string()); }),
                    }
                    continue;
                }
            };
            copies.insert(result.to_string());
            let incoming: Vec<String> = incoming.into_iter().filter_map(|value| match value {
                LlValue::Local(name) => Some(name.clone()),
                _ => None,
            }).collect();
            merges.push((result.to_string(), incoming));
        }
        for block in &tir.blocks {
            if let TirTerminator::Switch { selector: used, .. } | TirTerminator::Ret(Some(used)) = &block.terminator {
                looked_at.extend(used.split_whitespace().last().map(str::to_string));
            }
        }
        // A merged value that is truncated: its inputs count as looked at as a whole.
        looked_at.extend(merges.iter().filter(|(result, _)| low_bytes.contains_key(result)).map(|(result, _)| result.clone()));
        let mut changed = true;
        while changed {
            changed = false;
            for (result, incoming) in &merges {
                if copies.contains(result) && incoming.iter().any(|name| !copies.contains(name)) {
                    changed |= copies.remove(result);
                }
                if looked_at.contains(result) {
                    for name in incoming {
                        changed |= looked_at.insert(name.clone());
                    }
                }
            }
        }
        self.padding_data_sites = insts().filter_map(|(site, inst)| {
            if let Some(store) = inst.store().as_deref() {
                matches!(&store.0.value, LlValue::Local(name) if !copies.contains(name)).then_some((site, u64::MAX))
            } else {
                let result = inst.result.as_ref().filter(|_| inst.opcode == TirOpcode::Load)?;
                let seen = if looked_at.contains(result) { Some(u64::MAX) } else { low_bytes.get(result).copied() };
                seen.map(|bytes| (site, bytes))
            }
        }).collect();
    }

    fn padding_holds_data(&self, access: &LocalAccess<'_>, start: u64, len: u64, leaves: &[(u64, Vec<u32>, LlType)])
        -> Result<bool, String> {
        let constant = match access {
            LocalAccess::Load(_) => None,
            LocalAccess::Store(object) => match &object.value {
                LlValue::Local(_) => None,
                LlValue::Zero | LlValue::Undef => return Ok(false),
                LlValue::Int(value) | LlValue::Hex(value) => Some(*value),
                LlValue::SignedInt(value) => Some(*value as u64),
                _ => return Ok(true),
            },
        };
        let Some(value) = constant else {
            // Padding holds data here when the leaves leave a gap in the bytes this site looks at.
            let Some(&seen) = self.padding_data_sites.get(&self.current_tir_inst) else { return Ok(false) };
            let end = start + seen.min(len);
            let mut covered = 0;
            for (offset, _, ty) in leaves {
                covered += (offset + self.raw_type_size_align(ty)?.0).min(end).saturating_sub((*offset).max(start));
            }
            return Ok(covered < end - start);
        };
        let mut padding = value.to_le_bytes();
        for (offset, _, ty) in leaves {
            for byte in *offset..offset + self.raw_type_size_align(ty)?.0 {
                if let Some(slot) = padding.get_mut((byte - start) as usize) {
                    *slot = 0;
                }
            }
        }
        Ok(padding.iter().take(len as usize).any(|byte| *byte != 0))
    }

    fn leaf_bytes(&self, leaves: &[(u64, Vec<u32>, LlType)]) -> Result<u64, String> {
        leaves.iter().map(|(_, _, ty)| Ok(self.raw_type_size_align(ty)?.0)).sum()
    }

    pub(super) fn emit_local_leaf_access(
        &mut self,
        ptr: &TypedValue,
        pointee: &LlType,
        view: &LlType,
        access: LocalAccess<'_>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if !matches!(view, LlType::Int(32 | 64) | LlType::Vector(..))
            || !(self.is_thread_memory(ptr)? || self.is_plain_threadgroup(ptr)?
                || (matches!(access, LocalAccess::Load(_)) && self.is_constant_table(ptr)?))
            || type_contains_pointer(pointee)
        {
            return Ok(false);
        }
        let Some((lanes, bytes, lane_ty)) = self.byte_value_lanes(view)? else {
            return Ok(false);
        };
        let len = u64::from(lanes) * u64::from(bytes);
        let wide = matches!(view, LlType::Vector(_, 5..))
            || matches!(pointee, LlType::Vector(_, 5..));
        if !wide {
            if bitcast_width(pointee) == bitcast_width(view)
                || (matches!(pointee, LlType::Array(..))
                    && leading_array_covered_by_vector(pointee, view).is_some())
            {
                return Ok(false);
            }
            // Preserve whole-vector accesses and the existing float3 padding shuffle.
            if let (Some((LlType::Vector(elem, n), _)), LlType::Vector(other, m)) =
                (leading_vector_store_target(pointee), view)
            {
                if n <= 4 && (bitcast_width(&elem).map(|bits| bits * n) == bitcast_width(view)
                    || (n == 3 && *m == 4 && &elem == other))
                {
                    return Ok(false);
                }
            }
        }
        staged_emit(instructions, |out| {
            // A constant-expression address takes the same path as a named GEP.
            let mut ptr = ptr.clone();
            if let LlValue::Gep(gep) = &ptr.value {
                let name = format!("%air.constgep.local.{}", self.fresh());
                self.emit_gep_result(&name, &gep.clone(), out)?;
                ptr.value = LlValue::Local(name);
            }
            let ptr = &ptr;
            let LlType::Ptr(space) = ptr.ty else { return Ok(false) };
            let mut run = false;
            let (base, storage, parent, start) = if wide && is_scalar_storage_type(pointee)
                && bitcast_width(pointee) == bitcast_width(view)
            {
                // Vectors with more than four lanes are arrays in SPIR-V.
                (self.value_id(&ptr.value, &ptr.ty)?, self.pointer_storage_for(&ptr.value, space)?,
                    pointee.clone(), 0)
            } else if let Some(side) = self.leaf_memcpy_side(ptr, len, out)? {
                side
            } else {
                // A dynamic final subscript has no constant offset in its array.
                let LlValue::Local(name) = &ptr.value else { return Ok(false) };
                let Some(gep) = self.gep_provenance.get(name) else { return Ok(false) };
                if gep.root_indices.is_some()
                    || !((is_scalar_storage_type(pointee) && self.indexes_array_elements(gep))
                        || (const_index(gep.indices.last()).is_none()
                            && matches!(gep_parent_before_last(&gep.source_ty, &gep.indices), Some(LlType::Array(..)))))
                {
                    return Ok(false);
                }
                let Some((elem, count)) = self.gep_element_run(ptr, len)? else { return Ok(false) };
                if elem != *pointee || count < 2 {
                    return Ok(false);
                }
                run = true;
                (self.value_id(&ptr.value, &ptr.ty)?, self.pointer_storage_for(&ptr.value, space)?,
                    LlType::Array(Box::new(elem), count), 0)
            };
            let mut leaves = Vec::new();
            if !self.collect_memcpy_leaves(
                &parent, 0, start, start + len, &mut Vec::new(), &mut leaves,
            )? || leaves.is_empty() {
                return Ok(false);
            }
            // The retry that keeps every byte takes over.
            if self.leaf_bytes(&leaves)? < len
                && (self.padding_holds_data(&access, start, len, &leaves)? || self.touches_padded_union(ptr, &parent)?)
            {
                return Err("native emitter: an access reaches padding that can hold data".into());
            }
            // Keep the direct scalar bitcast, including an alias of element zero.
            if !wide && leaves.len() == 1 && bitcast_width(&leaves[0].2) == bitcast_width(view) {
                return Ok(false);
            }
            // A vector lane already has a word-to-subword load path.
            if matches!(access, LocalAccess::Load(_)) && !wide
                && matches!(parent, LlType::Vector(..)) && is_scalar_storage_type(pointee)
                && bitcast_width(pointee).is_some_and(|bits| bits > bytes * 8 && bits <= bytes * 32)
            {
                return Ok(false);
            }
            // Zero over the whole object stays one null store.
            if let LocalAccess::Store(object) = &access {
                if typed_value_is_zero(object) && !run && start == 0
                    && len == self.raw_type_size_align(&parent)?.0
                {
                    let zero = self.const_initializer_id(&LlValue::Zero, &parent)?;
                    out.push(Self::inst(Op::Store, None, None,
                        vec![Operand::IdRef(base), Operand::IdRef(zero)]));
                    return Ok(true);
                }
            }
            let mut fields = Vec::with_capacity(leaves.len());
            for (offset, path, ty) in leaves {
                let (root, path) = if run {
                    let Some(root) = self.emit_gep_provenance_lane_ptr(ptr, pointee, path[0], out)?
                        else { return Ok(false) };
                    (root, &path[1..])
                } else {
                    (base, path.as_slice())
                };
                let address = if path.is_empty() {
                    root
                } else {
                    self.emit_leaf_chain(root, storage, path, &ty, out)?
                };
                fields.push((((offset - start) * 8) as u32, address, ty));
            }
            let lane_width = bytes * 8;
            let mut parts = Vec::new();
            match access {
                LocalAccess::Load(result) => {
                    for (start, address, ty) in fields {
                        let id = self.local_op(Op::Load, &ty, vec![Operand::IdRef(address)], out)?;
                        parts.push(self.local_part(start, &ty, id, out)?);
                    }
                    let mut values = Vec::new();
                    for lane in 0..lanes {
                        let id = self.local_window(&parts, lane * lane_width, &lane_ty, out)?;
                        values.push(Operand::IdRef(id));
                    }
                    let op = if lanes == 1 { Op::CopyObject } else { Op::CompositeConstruct };
                    out.push(Self::inst(op, Some(self.type_id(view)?), Some(result), values));
                }
                LocalAccess::Store(object) => {
                    let value = self.value_id_in(&object.value, &object.ty, out)?;
                    for lane in 0..lanes {
                        let id = if lanes == 1 {
                            value
                        } else {
                            self.local_op(Op::CompositeExtract, &lane_ty,
                                vec![Operand::IdRef(value), Operand::LiteralBit32(lane)], out)?
                        };
                        parts.push(self.local_part(lane * lane_width, &lane_ty, id, out)?);
                    }
                    for (start, address, ty) in fields {
                        let id = self.local_window(&parts, start, &ty, out)?;
                        out.push(Self::inst(Op::Store, None, None,
                            vec![Operand::IdRef(address), Operand::IdRef(id)]));
                    }
                }
            }
            Ok(true)
        })
    }

    pub(super) fn emit_table_byte_load(
        &mut self,
        result: Word,
        ty: &LlType,
        byte: TableByte,
        out: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if !matches!(ty, LlType::Int(8 | 16 | 32 | 64) | LlType::Float | LlType::Half) {
            return Err(format!("native emitter: unsupported table byte load of {ty:?}"));
        }
        let TableByte { mut parent, start } = byte;
        let record = gep_pointee(&parent.source_ty, &parent.indices)?;
        let end = start + self.raw_type_size_align(ty)?.0;
        let mut leaves = Vec::new();
        if end > self.raw_type_size_align(&record)?.0
            || !self.collect_range_leaves(&record, 0, start, end, &mut Vec::new(), &mut leaves, true)?
        {
            return Err("native emitter: invalid constant table byte range".into());
        }
        let value = match leaves.as_slice() {
            [] => self.const_null(ty)?,
            [(at, path, leaf)] if *at <= start && end - at <= self.raw_type_size_align(leaf)?.0 => {
                parent.indices.extend(path.iter().map(|&i| TypedValue {
                    ty: LlType::Int(32), value: LlValue::Int(u64::from(i)),
                }));
                let ptr = self.value_id_in(&LlValue::Gep(Box::new(parent)), &LlType::Ptr(2), out)?;
                let id = self.local_op(Op::Load, leaf, vec![Operand::IdRef(ptr)], out)?;
                let part = self.local_part(0, leaf, id, out)?;
                self.local_window(&[part], ((start - at) * 8) as u32, ty, out)?
            }
            _ => return Err("native emitter: load crosses a constant table member boundary".into()),
        };
        out.push(Self::inst(Op::CopyObject, Some(self.type_id(ty)?), Some(result), vec![Operand::IdRef(value)]));
        Ok(())
    }

    pub(in crate::native::emitter) fn local_op(&mut self, op: Op, ty: &LlType, args: Vec<Operand>, out: &mut Vec<Instruction>)
        -> Result<Word, String>
    {
        let id = self.fresh();
        out.push(Self::inst(op, Some(self.type_id(ty)?), Some(id), args));
        Ok(id)
    }

    fn local_part(&mut self, start: u32, ty: &LlType, id: Word, out: &mut Vec<Instruction>)
        -> Result<Bits, String>
    {
        let width = bitcast_width(ty).ok_or("native emitter: nonnumeric local field")?;
        let id = if matches!(ty, LlType::Int(_)) {
            id
        } else {
            self.local_op(Op::Bitcast, &LlType::Int(width), vec![Operand::IdRef(id)], out)?
        };
        Ok(Bits { start, width, id })
    }

    // The same little-endian slice maps fields to lanes and lanes back to fields.
    fn local_window(&mut self, parts: &[Bits], start: u32, ty: &LlType, out: &mut Vec<Instruction>)
        -> Result<Word, String>
    {
        let width = bitcast_width(ty).ok_or("native emitter: nonnumeric local field")?;
        let int = LlType::Int(width);
        let mut acc = None;
        for part in parts {
            if part.start >= start + width || part.start + part.width <= start {
                continue;
            }
            let mut id = part.id;
            if part.start < start {
                let shift = self.const_uint(start - part.start)?;
                id = self.local_op(Op::ShiftRightLogical, &LlType::Int(part.width),
                    vec![Operand::IdRef(id), Operand::IdRef(shift)], out)?;
            }
            if part.width != width {
                id = self.local_op(Op::UConvert, &int, vec![Operand::IdRef(id)], out)?;
            }
            if part.start > start {
                let shift = self.const_uint(part.start - start)?;
                id = self.local_op(Op::ShiftLeftLogical, &int,
                    vec![Operand::IdRef(id), Operand::IdRef(shift)], out)?;
            }
            acc = Some(match acc {
                None => id,
                Some(prev) => self.local_op(Op::BitwiseOr, &int,
                    vec![Operand::IdRef(prev), Operand::IdRef(id)], out)?,
            });
        }
        let id = match acc {
            Some(id) => id,
            None => self.const_int(width, 0)?,
        };
        if *ty == int {
            Ok(id)
        } else {
            self.local_op(Op::Bitcast, ty, vec![Operand::IdRef(id)], out)
        }
    }
}

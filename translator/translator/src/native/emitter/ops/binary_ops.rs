use super::*;

fn binary_int_op_name(op: Op) -> &'static str {
    match op {
        Op::IAdd => "add",
        Op::ISub => "sub",
        Op::IMul => "mul",
        Op::UDiv => "udiv",
        Op::UMod => "urem",
        Op::SDiv => "sdiv",
        Op::SRem => "srem",
        Op::ShiftLeftLogical => "shl",
        Op::ShiftRightLogical => "lshr",
        Op::ShiftRightArithmetic => "ashr",
        Op::BitwiseAnd => "and",
        Op::BitwiseOr => "or",
        Op::BitwiseXor => "xor",
        _ => "integer arithmetic",
    }
}

impl Emitter {
    pub(in crate::native::emitter) fn emit_binary_float_op_resolved(
        &mut self,
        op: Op,
        lhs: TypedValue,
        rhs: TypedValue,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let result_ty = self.resolve_type(&lhs.ty)?;
        if let LlType::Vector(elem, n) = &result_ty {
            if *n > 4 {
                let elem_ty = (**elem).clone();
                let elem_type_id = self.type_id(&elem_ty)?;
                let result_type = self.type_id(&result_ty)?;
                let result = self.result_id(&name, &result_ty)?;
                let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
                let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
                let is_bf = bfloat_lanes(&elem_ty).is_some();
                let mut lanes = Vec::with_capacity(*n as usize);
                for i in 0..*n {
                    let a = self.fresh();
                    instructions.push(Self::inst(
                        Op::CompositeExtract,
                        Some(elem_type_id),
                        Some(a),
                        vec![Operand::IdRef(lhs_id), Operand::LiteralBit32(i)],
                    ));
                    let b = self.fresh();
                    instructions.push(Self::inst(
                        Op::CompositeExtract,
                        Some(elem_type_id),
                        Some(b),
                        vec![Operand::IdRef(rhs_id), Operand::LiteralBit32(i)],
                    ));
                    let r = if is_bf {
                        let a_f = self.bfloat_bits_to_float_shaped_id(a, 1, instructions)?;
                        let b_f = self.bfloat_bits_to_float_shaped_id(b, 1, instructions)?;
                        let float_ty = self.type_id(&LlType::Float)?;
                        let r_f = self.fresh();
                        instructions.push(Self::inst(
                            op,
                            Some(float_ty),
                            Some(r_f),
                            vec![Operand::IdRef(a_f), Operand::IdRef(b_f)],
                        ));
                        let r_bits = self.fresh();
                        self.emit_float_to_bfloat_bits_shaped(r_f, r_bits, 1, instructions)?;
                        r_bits
                    } else {
                        let r = self.fresh();
                        instructions.push(Self::inst(
                            op,
                            Some(elem_type_id),
                            Some(r),
                            vec![Operand::IdRef(a), Operand::IdRef(b)],
                        ));
                        r
                    };
                    lanes.push(Operand::IdRef(r));
                }
                instructions.push(Self::inst(
                    Op::CompositeConstruct,
                    Some(result_type),
                    Some(result),
                    lanes,
                ));
                return Ok(());
            }
        }
        if let Some(n) = bfloat_lanes(&result_ty) {
            let result = self.result_id(&name, &result_ty)?;
            let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
            let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
            let lhs_f32 = self.bfloat_bits_to_float_shaped_id(lhs_id, n, instructions)?;
            let rhs_f32 = self.bfloat_bits_to_float_shaped_id(rhs_id, n, instructions)?;
            let float_ty = self.type_id(&shaped_type(LlType::Float, n))?;
            let result_f32 = self.fresh();
            instructions.push(Self::inst(
                op,
                Some(float_ty),
                Some(result_f32),
                vec![Operand::IdRef(lhs_f32), Operand::IdRef(rhs_f32)],
            ));
            return self.emit_float_to_bfloat_bits_shaped(result_f32, result, n, instructions);
        }
        let result_type = self.type_id(&result_ty)?;
        let result = self.result_id(&name, &result_ty)?;
        let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
        let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
        instructions.push(Self::inst(
            op,
            Some(result_type),
            Some(result),
            vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
        ));
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_binary_int_op_resolved(
        &mut self,
        op: Op,
        lhs: TypedValue,
        rhs: TypedValue,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let result_ty = self.resolve_type(&lhs.ty)?;
        if op == Op::ISub && [&lhs.value, &rhs.value].into_iter().any(|v| {
            matches!(v, LlValue::Local(local) if self.table_ptrtoints.contains_key(local))
        }) {
            return self.emit_table_difference(name, &lhs.value, &rhs.value, instructions);
        }
        let lhs_sym = self.symbolic_buffer_address_for_value(&lhs.value).cloned();
        let rhs_sym = self.symbolic_buffer_address_for_value(&rhs.value).cloned();
        match (op, lhs_sym, rhs_sym) {
            (_, None, None) => {}
            (Op::IAdd, Some(_), None) | (Op::IAdd, None, Some(_)) => {
                self.extend_symbolic_buffer_address(&name, &lhs, &rhs);
            }
            (Op::ISub, Some(lhs_raw), Some(rhs_raw)) => {
                if !lhs_raw.unmodelable
                    && !rhs_raw.unmodelable
                    && lhs_raw.root == rhs_raw.root
                    && lhs_raw.addrspace == rhs_raw.addrspace
                {
                    let result_type = self.type_id(&result_ty)?;
                    let result = self.result_id(&name, &result_ty)?;
                    let lhs_id =
                        self.materialize_symbolic_byte_offset(&lhs_raw, &result_ty, instructions)?;
                    let rhs_id =
                        self.materialize_symbolic_byte_offset(&rhs_raw, &result_ty, instructions)?;
                    instructions.push(Self::inst(
                        Op::ISub,
                        Some(result_type),
                        Some(result),
                        vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
                    ));
                    self.record_int_alignment(&name, &result_ty, 1);
                    return Ok(());
                }
                return Err(format!(
                    "native emitter: sub ({name}) of symbolic buffer addresses from different or unmodelable buffers (`{}` vs `{}`) is unsupported without device addresses",
                    lhs_raw.root, rhs_raw.root
                ));
            }
            (op, _, _) => {
                return Err(format!(
                    "native emitter: {} ({name}) cannot read a symbolic buffer address placeholder without a device address",
                    binary_int_op_name(op)
                ));
            }
        }
        let int_alignment = match op {
            Op::IAdd | Op::ISub => add_int_alignment(
                self.int_value_alignment(&lhs.value),
                self.int_value_alignment(&rhs.value),
            ),
            Op::IMul => mul_int_alignment(
                self.int_value_alignment(&lhs.value),
                self.int_value_alignment(&rhs.value),
            ),
            Op::ShiftLeftLogical => {
                shift_left_int_alignment(self.int_value_alignment(&lhs.value), &rhs.value)
            }
            _ => 1,
        };
        if let Some(logical_op) = logical_op_for_bitwise(op, &result_ty) {
            let result_type = self.type_id(&result_ty)?;
            let result = self.result_id(&name, &result_ty)?;
            let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
            let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
            instructions.push(Self::inst(
                logical_op,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
            ));
            return Ok(());
        }
        if !is_integer_type(&result_ty) {
            return Err(format!(
                "native emitter: {op:?} currently supports scalar/vector integer types, got {result_ty:?}"
            ));
        }
        if let LlType::Vector(element, lanes) = &result_ty {
            if *lanes > 4 {
                let element_ty = self.resolve_type(element)?;
                let element_type = self.type_id(&element_ty)?;
                let result_type = self.type_id(&result_ty)?;
                let result = self.result_id(&name, &result_ty)?;
                let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
                let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
                let mut values = Vec::with_capacity(*lanes as usize);
                for lane in 0..*lanes {
                    let left = self.fresh();
                    instructions.push(Self::inst(
                        Op::CompositeExtract,
                        Some(element_type),
                        Some(left),
                        vec![Operand::IdRef(lhs_id), Operand::LiteralBit32(lane)],
                    ));
                    let right = self.fresh();
                    instructions.push(Self::inst(
                        Op::CompositeExtract,
                        Some(element_type),
                        Some(right),
                        vec![Operand::IdRef(rhs_id), Operand::LiteralBit32(lane)],
                    ));
                    let value = self.fresh();
                    instructions.push(Self::inst(
                        op,
                        Some(element_type),
                        Some(value),
                        vec![Operand::IdRef(left), Operand::IdRef(right)],
                    ));
                    values.push(Operand::IdRef(value));
                }
                instructions.push(Self::inst(
                    Op::CompositeConstruct,
                    Some(result_type),
                    Some(result),
                    values,
                ));
                self.record_int_alignment(&name, &result_ty, int_alignment);
                return Ok(());
            }
        }
        let result_type = self.type_id(&result_ty)?;
        let result = self.result_id(&name, &result_ty)?;
        let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
        let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
        if let Some(bits) = nonstandard_scalar_int_bits(&result_ty) {
            let lhs_id = if op == Op::ShiftRightArithmetic {
                self.signed_operand(lhs_id, &result_ty, instructions)?
            } else {
                lhs_id
            };
            let tmp = self.fresh();
            instructions.push(Self::inst(
                op,
                Some(result_type),
                Some(tmp),
                vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
            ));
            let legal = spirv_int_width(bits)?;
            let mask = self.const_int(legal, (1u64 << bits) - 1)?;
            instructions.push(Self::inst(
                Op::BitwiseAnd,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(tmp), Operand::IdRef(mask)],
            ));
        } else {
            instructions.push(Self::inst(
                op,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
            ));
        }
        self.record_int_alignment(&name, &result_ty, int_alignment);
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_signed_binary_int_op_resolved(
        &mut self,
        op: Op,
        lhs: TypedValue,
        rhs: TypedValue,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let result_ty = self.resolve_type(&lhs.ty)?;
        if self.symbolic_buffer_address_for_value(&lhs.value).is_some()
            || self.symbolic_buffer_address_for_value(&rhs.value).is_some()
        {
            return Err(format!(
                "native emitter: {} ({name}) cannot read a symbolic buffer address placeholder without a device address",
                binary_int_op_name(op)
            ));
        }
        if !is_integer_type(&result_ty) {
            return Err(format!(
                "native emitter: {op:?} currently supports scalar/vector integer types, got {result_ty:?}"
            ));
        }
        if nonstandard_scalar_int_bits(&result_ty).is_some() {
            return Err(format!("native emitter: {op:?} on {result_ty:?} is unsupported"));
        }
        let signed_type = self.signed_int_type_id(&result_ty)?;
        let canonical_type = self.type_id(&result_ty)?;
        let result = self.result_id(&name, &result_ty)?;
        let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
        let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
        let lhs_signed = self.fresh();
        instructions.push(Self::inst(
            Op::Bitcast,
            Some(signed_type),
            Some(lhs_signed),
            vec![Operand::IdRef(lhs_id)],
        ));
        let rhs_signed = self.fresh();
        instructions.push(Self::inst(
            Op::Bitcast,
            Some(signed_type),
            Some(rhs_signed),
            vec![Operand::IdRef(rhs_id)],
        ));
        let signed_result = if op == Op::SRem {
            let quotient = self.fresh();
            instructions.push(Self::inst(
                Op::SDiv,
                Some(signed_type),
                Some(quotient),
                vec![Operand::IdRef(lhs_signed), Operand::IdRef(rhs_signed)],
            ));
            let product = self.fresh();
            instructions.push(Self::inst(
                Op::IMul,
                Some(signed_type),
                Some(product),
                vec![Operand::IdRef(quotient), Operand::IdRef(rhs_signed)],
            ));
            let remainder = self.fresh();
            instructions.push(Self::inst(
                Op::ISub,
                Some(signed_type),
                Some(remainder),
                vec![Operand::IdRef(lhs_signed), Operand::IdRef(product)],
            ));
            remainder
        } else {
            let signed_result = self.fresh();
            instructions.push(Self::inst(
                op,
                Some(signed_type),
                Some(signed_result),
                vec![Operand::IdRef(lhs_signed), Operand::IdRef(rhs_signed)],
            ));
            signed_result
        };
        instructions.push(Self::inst(
            Op::Bitcast,
            Some(canonical_type),
            Some(result),
            vec![Operand::IdRef(signed_result)],
        ));
        self.record_int_alignment(&name, &result_ty, 1);
        Ok(())
    }
}

impl Emitter {
    fn emit_float_op_collecting_results(
        &mut self,
        op: Op,
        lhs: TypedValue,
        rhs: TypedValue,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Vec<Word>, String> {
        let emitted_before = instructions.len();
        self.emit_binary_float_op_resolved(op, lhs, rhs, name, instructions)?;
        Ok(instructions[emitted_before..]
            .iter()
            .filter(|instruction| {
                matches!(
                    instruction.class.opcode,
                    Op::FMul | Op::FAdd | Op::FSub | Op::FDiv | Op::FNegate
                )
            })
            .filter_map(|instruction| instruction.result_id)
            .collect())
    }

    pub(in crate::native::emitter) fn emit_float_op_granting(
        &mut self,
        op: Op,
        lhs: TypedValue,
        rhs: TypedValue,
        name: String,
        mode: crate::native::tir::FloatMathMode,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let results = self.emit_float_op_collecting_results(op, lhs, rhs, name, instructions)?;
        if results.is_empty() {
            return Ok(());
        }
        let granted = [
            (mode.not_nan, spirv::FPFastMathMode::NOT_NAN),
            (mode.not_inf, spirv::FPFastMathMode::NOT_INF),
            (mode.signed_zero_insignificant, spirv::FPFastMathMode::NSZ),
            (mode.allow_reciprocal, spirv::FPFastMathMode::ALLOW_RECIP),
            (mode.allow_contract, spirv::FPFastMathMode::ALLOW_CONTRACT),
            (mode.allow_reassociate, spirv::FPFastMathMode::ALLOW_REASSOC),
        ]
        .into_iter()
        .filter(|(permitted, _)| *permitted)
        .fold(spirv::FPFastMathMode::NONE, |mask, (_, bit)| mask | bit);
        self.require_capability(Capability::FloatControls2);
        self.require_extension("SPV_KHR_float_controls2");
        for result in results {
            self.module.annotations.push(Self::inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(result),
                    Operand::Decoration(spirv::Decoration::FPFastMathMode),
                    Operand::FPFastMathMode(granted),
                ],
            ));
        }
        Ok(())
    }
}

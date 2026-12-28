use super::*;

impl Emitter {
    /// Vectors of more than four lanes are arrays, and the bit helpers take 32-bit lanes at most: those go lane by lane.
    pub(in crate::native::emitter) fn emit_llvm_int_helper_by_lane(
        &mut self,
        call: &LlCall,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if !is_llvm_int_helper(&call.callee) {
            return Ok(false);
        }
        let result_ty = self.resolve_type(&call.ret)?;
        let LlType::Vector(element, lanes) = &result_ty else {
            return Ok(false);
        };
        let LlType::Int(bits) = **element else {
            return Ok(false);
        };
        let Some((family, _)) = call.callee.rsplit_once('.') else {
            return Ok(false);
        };
        let whole = match family {
            "llvm.fshl" | "llvm.fshr" | "llvm.cttz" | "llvm.ctlz" => false,
            "llvm.ctpop" | "llvm.bitreverse" => bits == 32,
            _ => true,
        };
        if whole && *lanes <= 4 {
            return Ok(false);
        }
        let mut args = Vec::with_capacity(call.args.len());
        for arg in &call.args {
            let ty = self.resolve_type(&arg.ty)?;
            args.push(match ty {
                LlType::Bool => None, // the flag of abs, cttz and ctlz
                ty if ty == result_ty => Some(self.value_id_in(&arg.value, &arg.ty, instructions)?),
                ty => {
                    return Err(format!(
                        "native emitter: {} operand/result type mismatch {ty:?}, {result_ty:?}",
                        call.callee
                    ))
                }
            });
        }
        let mut results = Vec::with_capacity(*lanes as usize);
        for lane in 0..*lanes {
            let mut scalar = LlCall {
                ret: (**element).clone(),
                callee: format!("{family}.i{bits}"),
                ..call.clone()
            };
            for (index, (arg, vector)) in scalar.args.iter_mut().zip(&args).enumerate() {
                let Some(vector) = *vector else { continue };
                let parts = vec![Operand::IdRef(vector), Operand::LiteralBit32(lane)];
                let id = self.local_op(Op::CompositeExtract, element, parts, instructions)?;
                // LLVM quotes a name with '@', so no value of the function has this one.
                let local = format!("{name}@{lane}.{index}");
                self.values.insert(local.clone(), (id, (**element).clone()));
                *arg = TypedValue { ty: (**element).clone(), value: LlValue::Local(local) };
            }
            let local = format!("{name}@{lane}");
            self.emit_value_call_resolved(local.clone(), scalar, instructions)?;
            results.push(Operand::IdRef(self.value_id(&LlValue::Local(local), element)?));
        }
        let result_type = self.type_id(&result_ty)?;
        let result = self.result_id(name, &result_ty)?;
        instructions.push(Self::inst(
            Op::CompositeConstruct,
            Some(result_type),
            Some(result),
            results,
        ));
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_umul_overflow(
        &mut self,
        call: &LlCall,
        bits: u32,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let word = LlType::Int(bits);
        let ret = LlType::Struct(vec![word.clone(), LlType::Bool]);
        if call.args.len() != 2
            || call.args.iter().any(|a| a.ty != word)
            || self.resolve_type(&call.ret)? != ret
        {
            return Err(format!("native emitter: invalid signature for {}", call.callee));
        }
        let mut operands = Vec::new();
        for arg in &call.args {
            operands.push(Operand::IdRef(self.value_id_in(&arg.value, &word, instructions)?));
        }
        let pair = LlType::Struct(vec![word.clone(), word.clone()]);
        let product = self.local_op(Op::UMulExtended, &pair, operands, instructions)?;
        let part = |index| vec![Operand::IdRef(product), Operand::LiteralBit32(index)];
        let low = self.local_op(Op::CompositeExtract, &word, part(0), instructions)?;
        let high = self.local_op(Op::CompositeExtract, &word, part(1), instructions)?;
        let zero = self.const_int(bits, 0)?;
        let overflow = self.local_op(
            Op::INotEqual,
            &LlType::Bool,
            vec![Operand::IdRef(high), Operand::IdRef(zero)],
            instructions,
        )?;
        instructions.push(Self::inst(
            Op::CompositeConstruct,
            Some(self.type_id(&ret)?),
            Some(self.result_id(name, &ret)?),
            vec![Operand::IdRef(low), Operand::IdRef(overflow)],
        ));
        Ok(())
    }

    /// `llvm.ctpop` and `llvm.bitreverse`. Vulkan has both for 32-bit integers only.
    pub(in crate::native::emitter) fn emit_llvm_bits_call(
        &mut self,
        call: &LlCall,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let op = if call.callee.starts_with("llvm.ctpop.") {
            Op::BitCount
        } else if call.callee.starts_with("llvm.bitreverse.") {
            Op::BitReverse
        } else {
            return Ok(false);
        };
        let [value] = call.args.as_slice() else {
            return Err(format!(
                "native emitter: {} expects one operand",
                call.callee
            ));
        };
        let result_ty = self.resolve_type(&call.ret)?;
        let value_ty = self.resolve_type(&value.ty)?;
        if !is_integer_type(&result_ty) || value_ty != result_ty {
            return Err(format!(
                "native emitter: {} operand/result type mismatch {value_ty:?}, {result_ty:?}",
                call.callee
            ));
        }

        let mut value = self.value_id_in(&value.value, &value.ty, instructions)?;
        let bits = match result_ty {
            LlType::Int(bits) => bits,
            _ => 32, // the other vectors went lane by lane
        };
        let carrier = spirv_int_width(bits)?;
        let (word, long) = (LlType::Int(32), LlType::Int(64));
        if carrier < 32 {
            value = self.local_op(Op::UConvert, &word, vec![Operand::IdRef(value)], instructions)?;
        }
        let working = carrier.max(32);
        if op == Op::BitReverse && bits != working {
            // From the top of the word the N bits come out at its bottom.
            let shift = self.const_int(working, u64::from(working - bits))?;
            let args = vec![Operand::IdRef(value), Operand::IdRef(shift)];
            value = self.local_op(Op::ShiftLeftLogical, &LlType::Int(working), args, instructions)?;
        }
        if carrier == 64 {
            let offset = self.const_int(64, 32)?;
            let args = vec![Operand::IdRef(value), Operand::IdRef(offset)];
            let high = self.local_op(Op::ShiftRightLogical, &long, args, instructions)?;
            let mut halves = [value, high];
            for half in &mut halves {
                *half = self.local_op(Op::UConvert, &word, vec![Operand::IdRef(*half)], instructions)?;
                *half = self.local_op(op, &word, vec![Operand::IdRef(*half)], instructions)?;
            }
            if op == Op::BitCount {
                let args = halves.map(Operand::IdRef).to_vec();
                let sum = self.local_op(Op::IAdd, &word, args, instructions)?;
                self.local_op(Op::UConvert, &result_ty, vec![Operand::IdRef(sum)], instructions)?;
            } else {
                for half in &mut halves {
                    *half = self.local_op(Op::UConvert, &long, vec![Operand::IdRef(*half)], instructions)?;
                }
                let args = vec![Operand::IdRef(halves[0]), Operand::IdRef(offset)];
                let high = self.local_op(Op::ShiftLeftLogical, &long, args, instructions)?;
                let args = vec![Operand::IdRef(high), Operand::IdRef(halves[1])];
                self.local_op(Op::BitwiseOr, &result_ty, args, instructions)?;
            }
        } else {
            let ty = if carrier < 32 { &word } else { &result_ty };
            let id = self.local_op(op, ty, vec![Operand::IdRef(value)], instructions)?;
            if carrier < 32 {
                self.local_op(Op::UConvert, &result_ty, vec![Operand::IdRef(id)], instructions)?;
            }
        }
        let result = self.result_id(name, &result_ty)?;
        instructions.last_mut().expect("the result").result_id = Some(result);
        self.record_int_alignment(name, &result_ty, 1);
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_llvm_int_minmax_call(
        &mut self,
        call: &LlCall,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let cmp_op = if call.callee.starts_with("llvm.umax.") {
            Op::UGreaterThan
        } else if call.callee.starts_with("llvm.umin.") {
            Op::ULessThan
        } else if call.callee.starts_with("llvm.smax.") {
            Op::SGreaterThan
        } else if call.callee.starts_with("llvm.smin.") {
            Op::SLessThan
        } else {
            return Ok(false);
        };
        if call.args.len() != 2 {
            return Err(format!(
                "native emitter: {} expects two operands",
                call.callee
            ));
        }
        let result_ty = self.resolve_type(&call.ret)?;
        if !is_integer_type(&result_ty) {
            return Err(format!(
                "native emitter: {} expects integer result, got {result_ty:?}",
                call.callee
            ));
        }
        let lhs = &call.args[0];
        let rhs = &call.args[1];
        let lhs_ty = self.resolve_type(&lhs.ty)?;
        let rhs_ty = self.resolve_type(&rhs.ty)?;
        if lhs_ty != result_ty || rhs_ty != result_ty {
            return Err(format!(
                "native emitter: {} operand/result type mismatch {lhs_ty:?}, {rhs_ty:?}, {result_ty:?}",
                call.callee
            ));
        }
        let cmp_ty = int_compare_result_type(&result_ty)?;
        let cmp_ty_id = self.type_id(&cmp_ty)?;
        let result_ty_id = self.type_id(&result_ty)?;
        let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
        let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
        let (lhs_order, rhs_order) = if matches!(cmp_op, Op::SGreaterThan | Op::SLessThan) {
            (
                self.signed_operand(lhs_id, &result_ty, instructions)?,
                self.signed_operand(rhs_id, &result_ty, instructions)?,
            )
        } else {
            (lhs_id, rhs_id)
        };
        let cmp = self.fresh();
        instructions.push(Self::inst(
            cmp_op,
            Some(cmp_ty_id),
            Some(cmp),
            vec![Operand::IdRef(lhs_order), Operand::IdRef(rhs_order)],
        ));
        let result = self.result_id(name, &result_ty)?;
        instructions.push(Self::inst(
            Op::Select,
            Some(result_ty_id),
            Some(result),
            vec![
                Operand::IdRef(cmp),
                Operand::IdRef(lhs_id),
                Operand::IdRef(rhs_id),
            ],
        ));
        self.record_int_alignment(name, &result_ty, 1);
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_llvm_abs_call(
        &mut self,
        call: &LlCall,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if !call.callee.starts_with("llvm.abs.") {
            return Ok(false);
        }
        if call.args.len() != 2 {
            return Err(format!(
                "native emitter: {} expects two operands",
                call.callee
            ));
        }
        let result_ty = self.resolve_type(&call.ret)?;
        if !is_integer_type(&result_ty) {
            return Err(format!(
                "native emitter: {} expects integer result, got {result_ty:?}",
                call.callee
            ));
        }
        let value_ty = self.resolve_type(&call.args[0].ty)?;
        if value_ty != result_ty {
            return Err(format!(
                "native emitter: {} operand/result type mismatch {value_ty:?}, {result_ty:?}",
                call.callee
            ));
        }
        let poison_ty = self.resolve_type(&call.args[1].ty)?;
        if poison_ty != LlType::Bool {
            return Err(format!(
                "native emitter: {} poison flag is {poison_ty:?}",
                call.callee
            ));
        }

        let result_type = self.type_id(&result_ty)?;
        let value = self.value_id_in(&call.args[0].value, &call.args[0].ty, instructions)?;
        let value = self.signed_operand(value, &result_ty, instructions)?;
        let result = self.result_id(name, &result_ty)?;
        let glsl = self.glsl_ext_inst_import();
        instructions.push(Self::inst(
            Op::ExtInst,
            Some(result_type),
            Some(result),
            vec![
                Operand::IdRef(glsl),
                Operand::LiteralExtInstInteger(GlslStd450Op::SAbs as u32),
                Operand::IdRef(value),
            ],
        ));
        self.record_int_alignment(name, &result_ty, 1);
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_air_saturating_add_sub_call(
        &mut self,
        call: &LlCall,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        // clang turns some addsat/subsat calls into the LLVM spelling of the same operation
        const MEMBERS: [(&str, bool, bool); 8] = [
            ("air.add_sat.u.", true, false),
            ("air.add_sat.s.", true, true),
            ("air.sub_sat.u.", false, false),
            ("air.sub_sat.s.", false, true),
            ("llvm.uadd.sat.", true, false),
            ("llvm.sadd.sat.", true, true),
            ("llvm.usub.sat.", false, false),
            ("llvm.ssub.sat.", false, true),
        ];
        let Some(&(_, is_add, signed)) = MEMBERS
            .iter()
            .find(|(prefix, _, _)| call.callee.starts_with(prefix))
        else {
            return Ok(false);
        };
        let (mut result_ty, mut width, mut lhs_id, mut rhs_id) =
            self.int_binary_operands(call, instructions, 2)?;
        // iN at the top of its carrier overflows exactly when the carrier does.
        let mut unused = None;
        if let Some(bits) = nonstandard_scalar_int_bits(&result_ty) {
            width = spirv_int_width(bits)?;
            result_ty = LlType::Int(width);
            let shift = Operand::IdRef(self.const_int(width, u64::from(width - bits))?);
            for id in [&mut lhs_id, &mut rhs_id] {
                let args = vec![Operand::IdRef(*id), shift.clone()];
                *id = self.local_op(Op::ShiftLeftLogical, &result_ty, args, instructions)?;
            }
            unused = Some(shift);
        }
        let cmp_ty_id = self.type_id(&int_compare_result_type(&result_ty)?)?;
        let result_ty_id = self.type_id(&result_ty)?;

        let raw = self.fresh();
        instructions.push(Self::inst(
            if is_add { Op::IAdd } else { Op::ISub },
            Some(result_ty_id),
            Some(raw),
            vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
        ));

        let (overflowed, limit) = if signed {
            let (left, right) = if is_add {
                ((lhs_id, raw), (rhs_id, raw))
            } else {
                ((lhs_id, rhs_id), (lhs_id, raw))
            };
            let disagree_left = self.fresh();
            instructions.push(Self::inst(
                Op::BitwiseXor,
                Some(result_ty_id),
                Some(disagree_left),
                vec![Operand::IdRef(left.0), Operand::IdRef(left.1)],
            ));
            let disagree_right = self.fresh();
            instructions.push(Self::inst(
                Op::BitwiseXor,
                Some(result_ty_id),
                Some(disagree_right),
                vec![Operand::IdRef(right.0), Operand::IdRef(right.1)],
            ));
            let both = self.fresh();
            instructions.push(Self::inst(
                Op::BitwiseAnd,
                Some(result_ty_id),
                Some(both),
                vec![
                    Operand::IdRef(disagree_left),
                    Operand::IdRef(disagree_right),
                ],
            ));
            let zero = self.const_null(&result_ty)?;
            let overflowed = self.fresh();
            instructions.push(Self::inst(
                Op::SLessThan,
                Some(cmp_ty_id),
                Some(overflowed),
                vec![Operand::IdRef(both), Operand::IdRef(zero)],
            ));
            let sign_bits = self.fresh();
            let shift = self.int_constant_like(&result_ty, i64::from(width - 1))?;
            instructions.push(Self::inst(
                Op::ShiftRightArithmetic,
                Some(result_ty_id),
                Some(sign_bits),
                vec![Operand::IdRef(lhs_id), Operand::IdRef(shift)],
            ));
            let int_max = self.int_constant_like(&result_ty, i64::MAX >> (64 - width))?;
            let limit = self.fresh();
            instructions.push(Self::inst(
                Op::BitwiseXor,
                Some(result_ty_id),
                Some(limit),
                vec![Operand::IdRef(sign_bits), Operand::IdRef(int_max)],
            ));
            (overflowed, limit)
        } else {
            let overflowed = self.fresh();
            instructions.push(Self::inst(
                Op::ULessThan,
                Some(cmp_ty_id),
                Some(overflowed),
                if is_add {
                    vec![Operand::IdRef(raw), Operand::IdRef(lhs_id)]
                } else {
                    vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)]
                },
            ));
            let limit = if is_add {
                self.int_constant_like(&result_ty, -1)?
            } else {
                self.const_null(&result_ty)?
            };
            (overflowed, limit)
        };

        let result = self.result_id(name, &call.ret)?;
        let selected = if unused.is_some() { self.fresh() } else { result };
        instructions.push(Self::inst(
            Op::Select,
            Some(result_ty_id),
            Some(selected),
            vec![
                Operand::IdRef(overflowed),
                Operand::IdRef(limit),
                Operand::IdRef(raw),
            ],
        ));
        if let Some(shift) = unused {
            instructions.push(Self::inst(
                Op::ShiftRightLogical,
                Some(result_ty_id),
                Some(result),
                vec![Operand::IdRef(selected), shift],
            ));
        }
        self.record_int_alignment(name, &call.ret, 1);
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_air_halving_add_call(
        &mut self,
        call: &LlCall,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        const MEMBERS: [(&str, bool, bool); 4] = [
            ("air.hadd.u.", false, false),
            ("air.hadd.s.", false, true),
            ("air.rhadd.u.", true, false),
            ("air.rhadd.s.", true, true),
        ];
        let Some(&(_, rounded, signed)) = MEMBERS
            .iter()
            .find(|(prefix, _, _)| call.callee.starts_with(prefix))
        else {
            return Ok(false);
        };
        let (result_ty, _, lhs_id, rhs_id) = self.int_binary_operands(call, instructions, 2)?;
        let result_ty_id = self.type_id(&result_ty)?;

        let common = self.fresh();
        instructions.push(Self::inst(
            if rounded {
                Op::BitwiseOr
            } else {
                Op::BitwiseAnd
            },
            Some(result_ty_id),
            Some(common),
            vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
        ));
        let differing = self.fresh();
        instructions.push(Self::inst(
            Op::BitwiseXor,
            Some(result_ty_id),
            Some(differing),
            vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
        ));
        let half = self.fresh();
        let one = self.int_constant_like(&result_ty, 1)?;
        instructions.push(Self::inst(
            if signed {
                Op::ShiftRightArithmetic
            } else {
                Op::ShiftRightLogical
            },
            Some(result_ty_id),
            Some(half),
            vec![Operand::IdRef(differing), Operand::IdRef(one)],
        ));
        let result = self.result_id(name, &result_ty)?;
        instructions.push(Self::inst(
            if rounded { Op::ISub } else { Op::IAdd },
            Some(result_ty_id),
            Some(result),
            vec![Operand::IdRef(common), Operand::IdRef(half)],
        ));
        self.record_int_alignment(name, &result_ty, 1);
        Ok(true)
    }

    fn int_binary_operands(
        &mut self,
        call: &LlCall,
        instructions: &mut Vec<Instruction>,
        arity: usize,
    ) -> Result<(LlType, u32, Word, Word), String> {
        if call.args.len() != arity {
            return Err(format!(
                "native emitter: {} expects {arity} operands",
                call.callee
            ));
        }
        let result_ty = self.resolve_type(&call.ret)?;
        let width = match &result_ty {
            LlType::Int(bits) => *bits,
            LlType::Vector(elem, _) => match elem.as_ref() {
                LlType::Int(bits) => *bits,
                _ => 0,
            },
            _ => 0,
        };
        if width == 0 {
            return Err(format!(
                "native emitter: {} expects integer result, got {result_ty:?}",
                call.callee
            ));
        }
        for arg in &call.args {
            let arg_ty = self.resolve_type(&arg.ty)?;
            if arg_ty != result_ty {
                return Err(format!(
                    "native emitter: {} operand/result type mismatch {arg_ty:?}, {result_ty:?}",
                    call.callee
                ));
            }
        }
        let lhs = self.value_id_in(&call.args[0].value, &call.args[0].ty, instructions)?;
        let rhs = self.value_id_in(&call.args[1].value, &call.args[1].ty, instructions)?;
        Ok((result_ty, width, lhs, rhs))
    }

    pub(in crate::native::emitter) fn emit_llvm_funnel_shift_call(
        &mut self,
        call: &LlCall,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let (suffix, to_right) = match call.callee.strip_prefix("llvm.fshr.i") {
            Some(suffix) => (Some(suffix), true),
            None => (call.callee.strip_prefix("llvm.fshl.i"), false),
        };
        let Some(bits) = suffix
            .and_then(|suffix| suffix.parse::<u32>().ok())
            .filter(|bits| matches!(bits, 2..=64))
        else {
            return Ok(false);
        };
        if call.args.len() != 3 {
            return Err(format!(
                "native emitter: {} expects three operands", call.callee
            ));
        }
        let result_ty = self.resolve_type(&call.ret)?;
        let int_ty = LlType::Int(bits);
        if result_ty != int_ty {
            return Err(format!(
                "native emitter: {} returned {result_ty:?}", call.callee
            ));
        }
        for arg in &call.args {
            let arg_ty = self.resolve_type(&arg.ty)?;
            if arg_ty != int_ty {
                return Err(format!(
                    "native emitter: {} operand is {arg_ty:?}", call.callee
                ));
            }
        }

        let uint = self.type_id(&int_ty)?;
        let bool_ty = self.type_id(&LlType::Bool)?;
        let result = self.result_id(name, &result_ty)?;
        let lhs = self.value_id_in(&call.args[0].value, &call.args[0].ty, instructions)?;
        let rhs = self.value_id_in(&call.args[1].value, &call.args[1].ty, instructions)?;
        let shift = self.value_id_in(&call.args[2].value, &call.args[2].ty, instructions)?;
        let odd = nonstandard_scalar_int_bits(&int_ty).is_some();
        let width = self.const_int(bits, u64::from(bits))?;
        let mask = self.const_int(bits, u64::from(bits - 1))?;
        let normalized_shift = self.fresh();
        instructions.push(Self::inst(
            if odd { Op::UMod } else { Op::BitwiseAnd },
            Some(uint),
            Some(normalized_shift),
            vec![Operand::IdRef(shift), Operand::IdRef(if odd { width } else { mask })],
        ));

        // the operand that a shift by 0 returns moves by the amount, the other one by the rest of the width
        let (kept, kept_op, other, other_op) = if to_right {
            (rhs, Op::ShiftRightLogical, lhs, Op::ShiftLeftLogical)
        } else {
            (lhs, Op::ShiftLeftLogical, rhs, Op::ShiftRightLogical)
        };
        let kept_part = self.fresh();
        instructions.push(Self::inst(
            kept_op,
            Some(uint),
            Some(kept_part),
            vec![Operand::IdRef(kept), Operand::IdRef(normalized_shift)],
        ));

        let mut inverse_shift = self.fresh();
        instructions.push(Self::inst(
            Op::ISub,
            Some(uint),
            Some(inverse_shift),
            vec![Operand::IdRef(width), Operand::IdRef(normalized_shift)],
        ));
        // A shift by all N bits stays inside the wider carrier; for the others it would be undefined.
        if !odd {
            let args = vec![Operand::IdRef(inverse_shift), Operand::IdRef(mask)];
            inverse_shift = self.local_op(Op::BitwiseAnd, &int_ty, args, instructions)?;
        }

        let other_raw = self.fresh();
        instructions.push(Self::inst(
            other_op,
            Some(uint),
            Some(other_raw),
            vec![Operand::IdRef(other), Operand::IdRef(inverse_shift)],
        ));
        let zero = self.const_int(bits, 0)?;
        let is_zero_shift = self.fresh();
        instructions.push(Self::inst(
            Op::IEqual,
            Some(bool_ty),
            Some(is_zero_shift),
            vec![Operand::IdRef(normalized_shift), Operand::IdRef(zero)],
        ));
        let other_part = self.fresh();
        instructions.push(Self::inst(
            Op::Select,
            Some(uint),
            Some(other_part),
            vec![
                Operand::IdRef(is_zero_shift),
                Operand::IdRef(zero),
                Operand::IdRef(other_raw),
            ],
        ));

        let merged = if odd { self.fresh() } else { result };
        instructions.push(Self::inst(
            Op::BitwiseOr,
            Some(uint),
            Some(merged),
            vec![Operand::IdRef(kept_part), Operand::IdRef(other_part)],
        ));
        if odd {
            let ones = self.const_int(bits, u64::MAX)?;
            instructions.push(Self::inst(
                Op::BitwiseAnd,
                Some(uint),
                Some(result),
                vec![Operand::IdRef(merged), Operand::IdRef(ones)],
            ));
        }
        self.record_int_alignment(name, &result_ty, 1);
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_llvm_count_zeros_call(
        &mut self,
        call: &LlCall,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let (suffix, leading) = match call.callee.strip_prefix("llvm.ctlz.i") {
            Some(suffix) => (Some(suffix), true),
            None => (call.callee.strip_prefix("llvm.cttz.i"), false),
        };
        let Some(bits) = suffix
            .and_then(|suffix| suffix.parse::<u32>().ok())
            .filter(|bits| matches!(bits, 2..=64))
        else {
            return Ok(false);
        };
        let [value, zero_undef] = call.args.as_slice() else {
            return Err(format!("native emitter: {} expects two operands", call.callee));
        };
        let int_ty = LlType::Int(bits);
        let (result_ty, value_ty) = (self.resolve_type(&call.ret)?, self.resolve_type(&value.ty)?);
        let zero_undef_ty = self.resolve_type(&zero_undef.ty)?;
        if result_ty != int_ty || value_ty != int_ty || zero_undef_ty != LlType::Bool {
            return Err(format!(
                "native emitter: {} got {value_ty:?}, {zero_undef_ty:?} and returned {result_ty:?}",
                call.callee
            ));
        }
        let zero_is_undef = matches!(zero_undef.value, LlValue::Bool(true));
        let word = LlType::Int(32);
        let carrier = spirv_int_width(bits)?;
        let value = self.value_id_in(&value.value, &value.ty, instructions)?;
        let glsl = self.glsl_ext_inst_import();
        let find = if leading { GlslStd450Op::FindUMsb } else { GlslStd450Op::FindILsb };
        let find_args = |id| {
            vec![
                Operand::IdRef(glsl),
                Operand::LiteralExtInstInteger(find as u32),
                Operand::IdRef(id),
            ]
        };

        // FindUMsb and FindILsb take 32-bit integers only and return -1 for zero.
        let low = if carrier == 32 {
            value
        } else {
            self.local_op(Op::UConvert, &word, vec![Operand::IdRef(value)], instructions)?
        };
        let mut count = self.local_op(Op::ExtInst, &word, find_args(low), instructions)?;
        if carrier == 64 {
            let thirty_two = self.const_int(64, 32)?;
            let args = vec![Operand::IdRef(value), Operand::IdRef(thirty_two)];
            let high = self.local_op(Op::ShiftRightLogical, &int_ty, args, instructions)?;
            let high = self.local_op(Op::UConvert, &word, vec![Operand::IdRef(high)], instructions)?;
            let in_high = self.local_op(Op::ExtInst, &word, find_args(high), instructions)?;
            let offset = self.const_uint(32)?;
            let args = vec![Operand::IdRef(in_high), Operand::IdRef(offset)];
            let in_high = self.local_op(Op::IAdd, &word, args, instructions)?;
            let (first, found, other) = if leading { (high, in_high, count) } else { (low, count, in_high) };
            let zero = self.const_uint(0)?;
            let args = vec![Operand::IdRef(first), Operand::IdRef(zero)];
            let any = self.local_op(Op::INotEqual, &LlType::Bool, args, instructions)?;
            let args = vec![Operand::IdRef(any), Operand::IdRef(found), Operand::IdRef(other)];
            count = self.local_op(Op::Select, &word, args, instructions)?;
        }
        if leading {
            let top = self.const_uint(bits - 1)?;
            let args = vec![Operand::IdRef(top), Operand::IdRef(count)];
            count = self.local_op(Op::ISub, &word, args, instructions)?;
        } else if !zero_is_undef {
            let zero = self.const_null(&int_ty)?;
            let args = vec![Operand::IdRef(value), Operand::IdRef(zero)];
            let is_zero = self.local_op(Op::IEqual, &LlType::Bool, args, instructions)?;
            let width = self.const_uint(bits)?;
            let args = vec![Operand::IdRef(is_zero), Operand::IdRef(width), Operand::IdRef(count)];
            count = self.local_op(Op::Select, &word, args, instructions)?;
        }
        if carrier != 32 {
            self.local_op(Op::UConvert, &int_ty, vec![Operand::IdRef(count)], instructions)?;
        }
        let result = self.result_id(name, &int_ty)?;
        instructions.last_mut().expect("the count").result_id = Some(result);
        self.record_int_alignment(name, &int_ty, 1);
        Ok(true)
    }
}

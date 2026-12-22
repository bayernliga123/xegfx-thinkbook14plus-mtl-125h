use crate::buffer_addresses::TABLE_BINDING;
use metal2vulkan::fxhash::HashMap;
use rspirv::{binary::Assemble, dr::{Instruction, Operand}, spirv::*};

fn id(o: &Operand) -> Option<u32> { if let Operand::IdRef(v) = o { Some(*v) } else { None } }
fn lit(o: &Operand) -> Option<u32> { if let Operand::LiteralBit32(v) = o { Some(*v) } else { None } }

fn scalar_align(ty: u32, defs: &HashMap<u32, &Instruction>, depth: usize) -> Option<u32> {
    if depth > 32 { return None; }
    let t = defs.get(&ty)?;
    match t.class.opcode {
        Op::TypeInt | Op::TypeFloat => {
            let width = lit(t.operands.first()?)?;
            if width < 8 || width % 8 != 0 { return None; }
            Some(width / 8)
        }
        Op::TypePointer => Some(8),
        Op::TypeVector | Op::TypeMatrix | Op::TypeArray | Op::TypeRuntimeArray => scalar_align(id(t.operands.first()?)?, defs, depth + 1),
        Op::TypeStruct => t.operands.iter().try_fold(1, |a, o| Some(a.max(scalar_align(id(o)?, defs, depth + 1)?))),
        _ => None,
    }
}

#[derive(Default, Debug, Clone, Copy, PartialEq, Eq)]
pub struct Report { pub mask: u32, pub req: u32, pub untraceable: bool, pub accesses: u32, pub clamped: u32 }

fn root_binding(mut p: u32, local: &HashMap<u32, &Instruction>, table: u32, consts: &HashMap<u32, u32>) -> Option<u32> {
    for _ in 0..64 {
        let d = *local.get(&p)?;
        let first_op = d.operands.iter().find_map(id)?;
        match d.class.opcode {
            Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::CopyObject | Op::Bitcast => p = first_op,
            Op::ConvertUToPtr => {
                let mut x = *local.get(&first_op)?;
                if x.class.opcode == Op::Bitcast {
                    let inner = x.operands.iter().find_map(id)?;
                    x = *local.get(&inner)?;
                }
                match x.class.opcode {
                    Op::Load => {
                        let ac_id = x.operands.iter().find_map(id)?;
                        let ac = *local.get(&ac_id)?;
                        if !matches!(ac.class.opcode, Op::AccessChain | Op::InBoundsAccessChain) { return None; }
                        let mut it = ac.operands.iter().filter_map(id);
                        let (Some(t), Some(z), Some(b), None) = (it.next(), it.next(), it.next(), it.next()) else { return None };
                        return (t == table && consts.get(&z) == Some(&0))
                            .then(|| consts.get(&b).copied().filter(|b| *b < 32))
                            .flatten();
                    }
                    Op::ConvertPtrToU => p = x.operands.iter().find_map(id)?,
                    Op::IAdd => {
                        let base = x.operands.iter().filter_map(id).find(|v| local.get(v).is_some_and(|d| d.class.opcode == Op::ConvertPtrToU))?;
                        p = local.get(&base)?.operands.iter().find_map(id)?;
                    }
                    _ => return None,
                }
            }
            _ => return None,
        }
    }
    None
}

pub fn guard(bytes: &[u8], safe: bool) -> Result<(Vec<u8>, Report), String> {
    let mut m = rspirv::dr::load_bytes(bytes).map_err(|e| e.to_string())?;
    let (changed, r) = guard_module(&mut m, safe)?;
    if changed {
        Ok((crate::words_to_le_bytes(&m.assemble()), r))
    } else {
        Ok((bytes.to_vec(), r))
    }
}

pub(crate) fn guard_module(m: &mut rspirv::dr::Module, safe: bool) -> Result<(bool, Report), String> {
    let mut r = Report::default();
    let mut clamps: Vec<(usize, usize, usize, usize, u32)> = Vec::new();
    {
        let defs: HashMap<u32, &Instruction> = m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i))).collect();
        let consts: HashMap<u32, u32> = m.types_global_values.iter().filter(|i| i.class.opcode == Op::Constant)
            .filter_map(|i| Some((i.result_id?, lit(i.operands.first()?)?))).collect();
        let table = m.annotations.iter().find_map(|a| match a.operands.as_slice() {
            [Operand::IdRef(n), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(b)] if *b == TABLE_BINDING => Some(*n),
            _ => None,
        }).unwrap_or(u32::MAX);
        let mut value_types = HashMap::default();
        for i in m.all_inst_iter() { if let (Some(n), Some(t)) = (i.result_id, i.result_type) { value_types.insert(n, t); } }
        let psb_pointee = |ptr: u32| -> Option<u32> {
            let t = defs.get(value_types.get(&ptr)?)?;
            (t.class.opcode == Op::TypePointer && t.operands.first() == Some(&Operand::StorageClass(StorageClass::PhysicalStorageBuffer)))
                .then(|| id(t.operands.get(1)?)).flatten()
        };
        for (fi, f) in m.functions.iter().enumerate() {
            let mut local: Option<HashMap<u32, &Instruction>> = None;
            for (bi, b) in f.blocks.iter().enumerate() {
                for (ii, i) in b.instructions.iter().enumerate() {
                    let at = match i.class.opcode { Op::Load => 1, Op::Store => 2, _ => continue };
                    let Some(ptr) = i.operands.first().and_then(id) else { continue };
                    let Some(pointee) = psb_pointee(ptr) else { continue };
                    let (Some(Operand::MemoryAccess(flags)), Some(a)) = (i.operands.get(at), i.operands.get(at + 1).and_then(lit)) else { continue };
                    if !flags.contains(MemoryAccess::ALIGNED) { continue; }
                    let scalar = scalar_align(pointee, &defs, 0);
                    if scalar.is_some_and(|s| a <= s) { continue; }
                    r.accesses += 1;
                    r.req = r.req.max(a);
                    let local_map = local.get_or_insert_with(|| {
                        f.blocks.iter().flat_map(|b| b.instructions.iter()).filter_map(|i| Some((i.result_id?, i))).collect()
                    });
                    match root_binding(ptr, local_map, table, &consts) {
                        Some(bnd) => r.mask |= 1 << bnd,
                        None => r.untraceable = true,
                    }
                    if safe {
                        if let Some(s) = scalar {
                            clamps.push((fi, bi, ii, at + 1, s));
                            r.clamped += 1;
                        }
                    }
                }
            }
        }
    }
    if safe && !clamps.is_empty() {
        for (fi, bi, ii, op_idx, s) in clamps {
            m.functions[fi].blocks[bi].instructions[ii].operands[op_idx] = Operand::LiteralBit32(s);
        }
        return Ok((true, r));
    }
    Ok((false, r))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::buffer_addresses::lower;
    use spirv_tools::{assembler::Assembler, val::Validator};
    const PAIR: &str = r#"
OpCapability Shader
OpCapability Int64
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf %out %gid
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %gid BuiltIn GlobalInvocationId
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 0
OpDecorate %out DescriptorSet 0
OpDecorate %out Binding 1
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%ulong = OpTypeInt 64 0
%v3 = OpTypeVector %uint 3
%pin = OpTypePointer Input %v3
%gid = OpVariable %pin Input
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%two = OpConstant %uint 2
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%out = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%g3 = OpLoad %v3 %gid
%g = OpCompositeExtract %uint %g3 0
%gl = OpUConvert %ulong %g
%c0 = OpUConvert %uint %gl
%m0 = OpIMul %uint %c0 %two
%p0 = OpInBoundsAccessChain %pu %buf %zero %m0
%x0 = OpLoad %uint %p0 Aligned 8
%c1 = OpUConvert %uint %gl
%m1 = OpIMul %uint %c1 %two
%w1 = OpIAdd %uint %one %m1
%p1 = OpInBoundsAccessChain %pu %buf %zero %w1
%x1 = OpLoad %uint %p1
%s = OpIAdd %uint %x0 %x1
%po = OpAccessChain %pu %out %zero %g
OpStore %po %s
OpReturn
OpFunctionEnd
"#;
    fn lowered(text: &str) -> Vec<u8> {
        let b = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).assemble(text, Default::default()).unwrap().as_bytes().to_vec();
        lower(&b).unwrap()
    }
    fn validate(b: &[u8]) {
        let w: Vec<u32> = b.chunks_exact(4).map(|w| u32::from_le_bytes(w.try_into().unwrap())).collect();
        spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&w, None).unwrap();
    }
    #[test] fn a_fused_pair_reports_its_binding_and_8_and_nothing_else() {
        let (_, r) = guard(&lowered(PAIR), false).unwrap();
        assert_eq!((r.mask, r.req, r.untraceable), (1, 8, false), "binding 0 needs 8; binding 1's Aligned-4 word is no promise: {r:?}");
    }
    #[test] fn the_safe_module_keeps_no_promise_and_validates() {
        let (safe, r) = guard(&lowered(PAIR), true).unwrap();
        validate(&safe);
        assert!(r.clamped >= 1);
        let (_, again) = guard(&safe, false).unwrap();
        assert_eq!((again.mask, again.accesses), (0, 0), "a safe module must report nothing: {again:?}");
    }
    #[test] fn an_unhinted_module_reports_no_promise() {
        let (bytes, r) = guard(&lowered(&PAIR.replace("%p0 Aligned 8", "%p0")), true).unwrap();
        assert_eq!((r.mask, r.accesses, r.clamped), (0, 0, 0));
        assert_eq!(bytes, lowered(&PAIR.replace("%p0 Aligned 8", "%p0")), "nothing to withdraw = the same bytes");
    }

    #[test] fn uvec2_table_bitcast_traces_root_binding() {
        let src = r#"
OpCapability Shader
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf %tab
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 3
OpDecorate %tarr ArrayStride 8
OpDecorate %tblock Block
OpMemberDecorate %tblock 0 Offset 0
OpDecorate %tab DescriptorSet 0
OpDecorate %tab Binding 640
OpDecorate %tab NonWritable
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%v2u = OpTypeVector %uint 2
%zero = OpConstant %uint 0
%c40 = OpConstant %uint 40
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%tarr = OpTypeRuntimeArray %v2u
%tblock = OpTypeStruct %tarr
%pt = OpTypePointer StorageBuffer %tblock
%tab = OpVariable %pt StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%tp = OpAccessChain %pu %tab %zero %c40 %zero
%tv = OpLoad %uint %tp
%bp = OpAccessChain %pu %buf %zero %zero
%bv = OpLoad %uint %bp Aligned 16
%s = OpIAdd %uint %tv %bv
OpReturn
OpFunctionEnd
"#;
        let (_, r) = guard(&lowered(src), false).unwrap();
        assert_eq!((r.mask, r.req, r.untraceable), (1 << 3, 16, false),
            "Load(uvec2) -> Bitcast(u64) -> ConvertUToPtr must resolve binding 3: {r:?}");
    }

    #[test] fn sub_byte_int_or_unclampable_pointee_returns_none_and_does_not_emit_aligned_zero() {
        let m = rspirv::dr::Module {
            types_global_values: vec![
                Instruction::new(Op::TypeInt, None, Some(1), vec![Operand::LiteralBit32(4), Operand::LiteralBit32(0)]),
                Instruction::new(Op::TypeInt, None, Some(2), vec![Operand::LiteralBit32(12), Operand::LiteralBit32(0)]),
                Instruction::new(Op::TypeInt, None, Some(3), vec![Operand::LiteralBit32(16), Operand::LiteralBit32(0)]),
                Instruction::new(Op::TypeBool, None, Some(4), vec![]),
            ],
            ..Default::default()
        };
        let defs: HashMap<u32, &Instruction> = m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i))).collect();
        assert_eq!(scalar_align(1, &defs, 0), None, "width < 8 must return None");
        assert_eq!(scalar_align(2, &defs, 0), None, "non-multiple-of-8 width must return None");
        assert_eq!(scalar_align(3, &defs, 0), Some(2));
        assert_eq!(scalar_align(4, &defs, 0), None);
    }
}

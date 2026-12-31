use crate::buffer_addresses::TABLE_BINDING;
use metal2vulkan::fxhash::{HashMap, HashSet};
use rspirv::{binary::Assemble, dr::{Instruction, Operand}, spirv::*};

pub const TABLE_ENTRIES: u32 = 64;
/// Minimum Vulkan `maxUniformBufferRange` (16 KiB). Keep UBO table sizing within this guaranteed bound.
pub const MAX_UBO_BYTES: u32 = 16384;
/// Entries the driver binds for the table (2 * NVMTL_NBUF + NVMTL_NTEX in nvmtl_vk.c).
pub const DRIVER_TABLE_ENTRIES: u32 = 192;

fn id(o: &Operand) -> Option<u32> { if let Operand::IdRef(v) = o { Some(*v) } else { None } }
fn lit(o: &Operand) -> Option<u32> { if let Operand::LiteralBit32(v) = o { Some(*v) } else { None } }

#[derive(Default, Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct TableAccessSummary {
    pub max_const_index: Option<u32>,
    pub has_dynamic_index: bool,
}

pub(crate) fn const_u32_map(defs: &HashMap<u32, Instruction>) -> HashMap<u32, u32> {
    let mut out = HashMap::default();
    for (&n, inst) in defs {
        if inst.class.opcode != Op::Constant { continue; }
        let Some(ty) = inst.result_type.and_then(|t| defs.get(&t)) else { continue };
        if ty.class.opcode != Op::TypeInt { continue; }
        let width = ty.operands.first().and_then(lit);
        let signed = ty.operands.get(1).and_then(lit) == Some(1);
        let val = match (width, inst.operands.as_slice()) {
            (Some(32), [Operand::LiteralBit32(v)]) => {
                if signed && (*v as i32) < 0 { continue; }
                *v
            }
            (Some(64), [Operand::LiteralBit64(v)]) => {
                if signed && (*v as i64) < 0 { continue; }
                match u32::try_from(*v) { Ok(v32) => v32, Err(_) => continue }
            }
            _ => continue,
        };
        out.insert(n, val);
    }
    out
}

/// Scans all `OpAccessChain`/`OpInBoundsAccessChain` accesses into `table` (binding 640)
/// across the module and summarizes the highest constant array index and whether any
/// dynamic (or non-constant/negative/out-of-range) array index is used.
pub(crate) fn scan_table_accesses(
    m: &rspirv::dr::Module,
    table: u32,
    defs: &HashMap<u32, Instruction>,
) -> TableAccessSummary {
    let consts = const_u32_map(defs);
    let mut summary = TableAccessSummary::default();
    for f in &m.functions {
        let mut depth: HashMap<u32, usize> = HashMap::default();
        depth.insert(table, 0);
        let mut processed: HashSet<u32> = HashSet::default();
        loop {
            let mut grew = false;
            for b in &f.blocks {
                for i in &b.instructions {
                    let Some(base) = i.operands.first().and_then(id) else { continue };
                    let Some(&d0) = depth.get(&base) else { continue };
                    match i.class.opcode {
                        Op::CopyObject => {
                            if let Some(res) = i.result_id {
                                if depth.insert(res, d0).is_none() {
                                    grew = true;
                                }
                            }
                        }
                        Op::AccessChain | Op::InBoundsAccessChain => {
                            let Some(res) = i.result_id else { continue };
                            if !processed.insert(res) { continue; }
                            let idx_ops = &i.operands[1..];
                            let mut cur_d = d0;
                            for op in idx_ops {
                                let Some(ix_id) = id(op) else {
                                    summary.has_dynamic_index = true;
                                    break;
                                };
                                if cur_d == 0 {
                                    if consts.get(&ix_id) != Some(&0) {
                                        summary.has_dynamic_index = true;
                                    }
                                } else if cur_d == 1 {
                                    match consts.get(&ix_id) {
                                        Some(&k) => {
                                            summary.max_const_index = Some(summary.max_const_index.map_or(k, |m| m.max(k)));
                                        }
                                        None => {
                                            summary.has_dynamic_index = true;
                                        }
                                    }
                                }
                                cur_d += 1;
                            }
                            depth.insert(res, cur_d);
                            grew = true;
                        }
                        Op::PtrAccessChain => {
                            summary.has_dynamic_index = true;
                        }
                        _ => {}
                    }
                }
            }
            if !grew { break; }
        }
    }
    summary
}

pub fn convert(bytes: &[u8]) -> Result<Vec<u8>, String> {
    let mut m = rspirv::dr::load_bytes(bytes).map_err(|e| e.to_string())?;
    if convert_module(&mut m)? {
        Ok(crate::words_to_le_bytes(&m.assemble()))
    } else {
        Ok(bytes.to_vec())
    }
}

/// Every view of the table: 64-bit addresses and pairs of words may each have a variable at the one binding.
pub(crate) fn convert_module(m: &mut rspirv::dr::Module) -> Result<bool, String> {
    let mut changed = false;
    while convert_view(m)? { changed = true; }
    Ok(changed)
}

fn convert_view(m: &mut rspirv::dr::Module) -> Result<bool, String> {
    let done: HashSet<u32> = m.types_global_values.iter()
        .filter(|i| i.class.opcode == Op::Variable && i.operands.first() == Some(&Operand::StorageClass(StorageClass::Uniform)))
        .filter_map(|i| i.result_id).collect();
    let Some(table) = m.annotations.iter().find_map(|a| match a.operands.as_slice() {
        [Operand::IdRef(n), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(b)] if *b == TABLE_BINDING && !done.contains(n) => Some(*n),
        _ => None,
    }) else { return Ok(false) };
    let defs: HashMap<u32, Instruction> = m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
    let tv = defs.get(&table).filter(|i| i.class.opcode == Op::Variable).ok_or("binding 640 is not a global variable")?;
    match tv.operands.first() {
        Some(Operand::StorageClass(StorageClass::Uniform)) => return Ok(false),
        Some(Operand::StorageClass(StorageClass::StorageBuffer)) => {}
        other => return Err(format!("binding 640 has storage class {other:?}")),
    }
    let ptr_ty = tv.result_type.ok_or("table without a type")?;
    let block = defs.get(&ptr_ty).and_then(|p| p.operands.get(1)).and_then(id).ok_or("table pointer without a pointee")?;
    let arr = defs.get(&block).filter(|s| s.class.opcode == Op::TypeStruct && s.operands.len() == 1)
        .and_then(|s| id(&s.operands[0])).ok_or("table block is not a one-member struct")?;
    let arr_def = defs.get(&arr).ok_or("table array missing")?;
    if !matches!(arr_def.class.opcode, Op::TypeRuntimeArray | Op::TypeArray) { return Err("table member is not an array".into()); }
    let elem = arr_def.operands.first().and_then(id).ok_or("table array without an element type")?;
    let stride = m.annotations.iter().find_map(|a| match a.operands.as_slice() {
        [Operand::IdRef(n), Operand::Decoration(Decoration::ArrayStride), Operand::LiteralBit32(s)] if *n == arr => Some(*s),
        _ => None,
    }).ok_or("table array has no ArrayStride")?;
    let access = scan_table_accesses(m, table, &defs);
    let mut table_entries = match access.max_const_index {
        Some(max_idx) if max_idx >= TABLE_ENTRIES => {
            let Some(needed) = max_idx.checked_add(1) else { return Ok(false) };
            if !needed.checked_mul(stride).is_some_and(|bytes| bytes <= MAX_UBO_BYTES) {
                return Ok(false);
            }
            needed
        }
        _ => TABLE_ENTRIES,
    };
    // A run-time index (bindless texture slot) can reach any entry the driver binds.
    if access.has_dynamic_index { table_entries = table_entries.max(DRIVER_TABLE_ENTRIES); }
    let mut next = m.header.as_ref().ok_or("no SPIR-V header")?.bound;
    let mut fresh = || { let n = next; next += 1; n };
    let uint = m.types_global_values.iter().find_map(|i| (i.class.opcode == Op::TypeInt && i.operands == [Operand::LiteralBit32(32), Operand::LiteralBit32(0)]).then(|| i.result_id).flatten());
    let uint = match uint { Some(u) => u, None => { let n = fresh(); m.types_global_values.push(Instruction::new(Op::TypeInt, None, Some(n), vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)])); n } };
    let (count, arr2, block2, ptr2) = (fresh(), fresh(), fresh(), fresh());
    let tpos = m.types_global_values.iter().position(|i| i.result_id == Some(table)).unwrap();
    let mut tvar = m.types_global_values.remove(tpos);
    m.types_global_values.extend([
        Instruction::new(Op::Constant, Some(uint), Some(count), vec![Operand::LiteralBit32(table_entries)]),
        Instruction::new(Op::TypeArray, None, Some(arr2), vec![Operand::IdRef(elem), Operand::IdRef(count)]),
        Instruction::new(Op::TypeStruct, None, Some(block2), vec![Operand::IdRef(arr2)]),
        Instruction::new(Op::TypePointer, None, Some(ptr2), vec![Operand::StorageClass(StorageClass::Uniform), Operand::IdRef(block2)]),
    ]);
    tvar.result_type = Some(ptr2);
    tvar.operands[0] = Operand::StorageClass(StorageClass::Uniform);
    m.types_global_values.push(tvar);
    m.annotations.retain(|a| !(a.class.opcode == Op::Decorate && a.operands.first() == Some(&Operand::IdRef(table))
        && matches!(a.operands.get(1), Some(Operand::Decoration(Decoration::NonWritable | Decoration::Restrict | Decoration::Aliased)))));
    m.annotations.extend([
        Instruction::new(Op::Decorate, None, None, vec![Operand::IdRef(arr2), Operand::Decoration(Decoration::ArrayStride), Operand::LiteralBit32(stride)]),
        Instruction::new(Op::Decorate, None, None, vec![Operand::IdRef(block2), Operand::Decoration(Decoration::Block)]),
        Instruction::new(Op::MemberDecorate, None, None, vec![Operand::IdRef(block2), Operand::LiteralBit32(0), Operand::Decoration(Decoration::Offset), Operand::LiteralBit32(0)]),
    ]);
    let mut uptr: HashMap<u32, u32> = HashMap::default();
    let mut derived: HashSet<u32> = HashSet::default();
    derived.insert(table);
    let mut new_types = Vec::new();
    for f in &mut m.functions {
        for b in &mut f.blocks {
            for i in &mut b.instructions {
                let mut use_count = 0usize;
                let mut first_is_derived = false;
                for (oi, op) in i.operands.iter().enumerate() {
                    if let Some(v) = id(op) {
                        if derived.contains(&v) {
                            use_count += 1;
                            if oi == 0 { first_is_derived = true; }
                        }
                    }
                }
                if use_count == 0 { continue; }
                match i.class.opcode {
                    Op::AccessChain | Op::InBoundsAccessChain if first_is_derived && use_count == 1 => {
                        let old = i.result_type.ok_or("access chain without a type")?;
                        let pointee = defs.get(&old).filter(|p| p.class.opcode == Op::TypePointer).and_then(|p| p.operands.get(1)).and_then(id)
                            .ok_or("table access chain type is not a pointer")?;
                        let t = *uptr.entry(old).or_insert_with(|| {
                            let n = next; next += 1;
                            new_types.push(Instruction::new(Op::TypePointer, None, Some(n), vec![Operand::StorageClass(StorageClass::Uniform), Operand::IdRef(pointee)]));
                            n
                        });
                        i.result_type = Some(t);
                        derived.insert(i.result_id.ok_or("access chain without a result")?);
                    }
                    Op::Load if use_count == 1 && first_is_derived => {}
                    op => return Err(format!("the table is used by {op:?} - only access chains and loads can move to a Uniform block")),
                }
            }
        }
    }
    let vpos = m.types_global_values.iter().position(|i| i.result_id == Some(table)).unwrap();
    for (k, t) in new_types.into_iter().enumerate() { m.types_global_values.insert(vpos + k, t); }
    m.header.as_mut().unwrap().bound = next;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::buffer_addresses::lower;
    use spirv_tools::{assembler::Assembler, val::{Validator, ValidatorOptions}};
    const K: &str = r#"
OpCapability Shader
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf %gid
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %gid BuiltIn GlobalInvocationId
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 3
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%v3 = OpTypeVector %uint 3
%pin = OpTypePointer Input %v3
%gid = OpVariable %pin Input
%zero = OpConstant %uint 0
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%g3 = OpLoad %v3 %gid
%g = OpCompositeExtract %uint %g3 0
%p = OpAccessChain %pu %buf %zero %g
%x = OpLoad %uint %p
OpStore %p %x
OpReturn
OpFunctionEnd
"#;
    fn validate_scalar(b: &[u8]) {
        let w: Vec<u32> = b.chunks_exact(4).map(|w| u32::from_le_bytes(w.try_into().unwrap())).collect();
        let mut o = ValidatorOptions::default(); o.scalar_block_layout = true;
        spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&w, Some(o)).unwrap();
    }
    fn lowered() -> Vec<u8> {
        let b = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).assemble(K, Default::default()).unwrap().as_bytes().to_vec();
        lower(&b).unwrap()
    }
    #[test] fn a_lowered_kernels_table_becomes_a_valid_uniform_block_at_640() {
        let out = convert(&lowered()).unwrap();
        validate_scalar(&out);
        let m = rspirv::dr::load_bytes(&out).unwrap();
        let sb_vars = m.types_global_values.iter().filter(|i| i.class.opcode == Op::Variable
            && i.operands.first() == Some(&Operand::StorageClass(StorageClass::StorageBuffer))).count();
        let u_vars = m.types_global_values.iter().filter(|i| i.class.opcode == Op::Variable
            && i.operands.first() == Some(&Operand::StorageClass(StorageClass::Uniform))).count();
        assert_eq!((sb_vars, u_vars), (0, 1), "the table is the one Uniform variable, no storage buffer is left");
    }
    #[test] fn converting_twice_changes_nothing_and_a_tableless_module_is_untouched() {
        let once = convert(&lowered()).unwrap();
        assert_eq!(convert(&once).unwrap(), once);
        let plain = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).assemble(K, Default::default()).unwrap().as_bytes().to_vec();
        assert_eq!(convert(&plain).unwrap(), plain, "binding 3 is not the table");
    }

    const BINDLESS_TABLE_BASE: &str = r#"
OpCapability Shader
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %tab %out %gid
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %gid BuiltIn GlobalInvocationId
OpDecorate %tarr ArrayStride 8
OpDecorate %tblock Block
OpMemberDecorate %tblock 0 Offset 0
OpDecorate %tab DescriptorSet 0
OpDecorate %tab Binding 640
OpDecorate %tab NonWritable
OpDecorate %oarr ArrayStride 4
OpDecorate %oblock Block
OpMemberDecorate %oblock 0 Offset 0
OpDecorate %out DescriptorSet 0
OpDecorate %out Binding 0
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%v2u = OpTypeVector %uint 2
%v3u = OpTypeVector %uint 3
%pin = OpTypePointer Input %v3u
%gid = OpVariable %pin Input
%zero = OpConstant %uint 0
%idx = OpConstant %uint 128
%tarr = OpTypeRuntimeArray %v2u
%tblock = OpTypeStruct %tarr
%pt = OpTypePointer StorageBuffer %tblock
%pu = OpTypePointer StorageBuffer %uint
%tab = OpVariable %pt StorageBuffer
%oarr = OpTypeRuntimeArray %uint
%oblock = OpTypeStruct %oarr
%po = OpTypePointer StorageBuffer %oblock
%out = OpVariable %po StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%g3 = OpLoad %v3u %gid
%g = OpCompositeExtract %uint %g3 0
%tp = OpAccessChain %pu %tab %zero %idx %zero
%tv = OpLoad %uint %tp
%op = OpAccessChain %pu %out %zero %zero
OpStore %op %tv
OpReturn
OpFunctionEnd
"#;

    #[test] fn bindless_constant_index_above_64_resizes_ubo_array_without_truncation() {
        let raw = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2))
            .assemble(BINDLESS_TABLE_BASE, Default::default()).unwrap().as_bytes().to_vec();
        let out = convert(&raw).unwrap();
        validate_scalar(&out);
        let m = rspirv::dr::load_bytes(&out).unwrap();
        let defs: HashMap<u32, Instruction> = m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
        let consts = const_u32_map(&defs);
        let table = m.annotations.iter().find_map(|a| match a.operands.as_slice() {
            [Operand::IdRef(n), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(640)] => Some(*n),
            _ => None,
        }).unwrap();
        assert_eq!(defs[&table].operands[0], Operand::StorageClass(StorageClass::Uniform));
        let ptr_ty = defs[&table].result_type.unwrap();
        let block = id(&defs[&ptr_ty].operands[1]).unwrap();
        let arr = id(&defs[&block].operands[0]).unwrap();
        assert_eq!(defs[&arr].class.opcode, Op::TypeArray);
        let len_id = id(&defs[&arr].operands[1]).unwrap();
        assert_eq!(consts[&len_id], 129, "OpTypeArray must fit index 128 (len 129), not truncate to 64");
    }

    #[test] fn dynamic_index_declares_the_bound_table_and_oversized_declines() {
        let dyn_src = BINDLESS_TABLE_BASE.replace("%tp = OpAccessChain %pu %tab %zero %idx %zero", "%tp = OpAccessChain %pu %tab %zero %g %zero");
        let dyn_raw = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2))
            .assemble(&dyn_src, Default::default()).unwrap().as_bytes().to_vec();
        let out = convert(&dyn_raw).unwrap();
        validate_scalar(&out);
        let m = rspirv::dr::load_bytes(&out).unwrap();
        let defs: HashMap<u32, Instruction> = m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
        let consts = const_u32_map(&defs);
        assert!(m.types_global_values.iter().any(|i| i.class.opcode == Op::TypeArray
            && i.operands.get(1).and_then(id).and_then(|c| consts.get(&c).copied()) == Some(DRIVER_TABLE_ENTRIES)),
            "a dynamic index gets the whole bound table");

        let huge_src = BINDLESS_TABLE_BASE.replace("%idx = OpConstant %uint 128", "%idx = OpConstant %uint 3000");
        let huge_raw = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2))
            .assemble(&huge_src, Default::default()).unwrap().as_bytes().to_vec();
        assert_eq!(convert(&huge_raw).unwrap(), huge_raw, "index exceeding 16 KiB UBO limit must decline table_ubo");
    }
}

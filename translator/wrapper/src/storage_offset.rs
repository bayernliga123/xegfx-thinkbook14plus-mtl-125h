// Rebase scalar 16-bit compute accesses on an aligned storage descriptor.
// The GPU still performs bounds checks through that descriptor.
//
// shortcut: requires an existing 64-bit binding-640 address table (created by
// buffer_addresses::lower); upgrade to synthesize a Uniform/StorageBuffer table
// if a 16-bit-only kernel with zero lowered buffers ever needs subrange offsets.
use crate::buffer_addresses::TABLE_BINDING;
use metal2vulkan::fxhash::{HashMap, HashSet};
use rspirv::{
    binary::Assemble,
    dr::{Instruction, Operand},
    spirv::*,
};
use std::collections::BTreeMap;

const MAX_REBASE_ALIGN: u32 = 16;
const INDEX_LIMIT: u32 = 0x7fff_fff0;
const OOB_INDEX: u32 = 0x7fff_ffff;

fn id(operand: &Operand) -> Option<u32> {
    match operand {
        Operand::IdRef(value) => Some(*value),
        _ => None,
    }
}

pub fn rebase_with_align(bytes: &[u8], align: u32) -> Result<Option<(Vec<u8>, u32)>, String> {
    if align == 1 || align == 2 {
        return Ok(None);
    }
    if !align.is_power_of_two() || align < 4 || align > MAX_REBASE_ALIGN {
        return Err(format!("unsupported storage buffer offset alignment {align}"));
    }
    let align_mask = align - 1;
    let mut module = rspirv::dr::load_bytes(bytes).map_err(|error| error.to_string())?;
    let mut bindings_map: HashMap<u32, u32> = HashMap::default();
    let mut sets_map: HashMap<u32, u32> = HashMap::default();
    let mut array_strides: HashMap<u32, u32> = HashMap::default();
    let mut has_table_binding = false;
    for ann in &module.annotations {
        if ann.class.opcode != Op::Decorate {
            continue;
        }
        if let [Operand::IdRef(var), Operand::Decoration(dec), Operand::LiteralBit32(value)] =
            ann.operands.as_slice()
        {
            match *dec {
                Decoration::Binding => {
                    if *value == TABLE_BINDING {
                        has_table_binding = true;
                    }
                    bindings_map.entry(*var).or_insert(*value);
                }
                Decoration::DescriptorSet => {
                    sets_map.entry(*var).or_insert(*value);
                }
                Decoration::ArrayStride => {
                    array_strides.entry(*var).or_insert(*value);
                }
                _ => {}
            }
        }
    }
    if !has_table_binding {
        return Ok(None);
    }

    let (table_id, storage, table_elem, uint, mut roots, const_zeros) = {
        let globals = &module.types_global_values;
        let mut global_defs: HashMap<u32, &Instruction> =
            HashMap::with_capacity_and_hasher(globals.len(), Default::default());
        for inst in globals {
            if let Some(res) = inst.result_id {
                global_defs.insert(res, inst);
            }
        }
        let pointee = |pointer| global_defs.get(&pointer)?.operands.get(1).and_then(id);
        let table = globals.iter().find(|var| {
            var.class.opcode == Op::Variable
                && var.result_id.is_some_and(|v| {
                    bindings_map.get(&v) == Some(&TABLE_BINDING) && sets_map.get(&v) == Some(&0)
                })
        });
        let Some(table) = table else { return Ok(None) };
        let table_id = table.result_id.unwrap();
        let Some(Operand::StorageClass(storage)) = table.operands.first() else {
            return Ok(None);
        };
        let storage = *storage;
        if !matches!(storage, StorageClass::StorageBuffer | StorageClass::Uniform) {
            return Ok(None);
        }
        let Some(table_block_id) = table.result_type.and_then(pointee) else {
            return Ok(None);
        };
        let Some(&table_block) = global_defs.get(&table_block_id) else {
            return Ok(None);
        };
        let [Operand::IdRef(table_array)] = table_block.operands.as_slice() else {
            return Ok(None);
        };
        let Some(&table_array_def) = global_defs.get(table_array) else {
            return Ok(None);
        };
        let table_member_zero = module.annotations.iter().any(|ann| {
            ann.class.opcode == Op::MemberDecorate
                && ann.operands
                    == [
                        Operand::IdRef(table_block_id),
                        Operand::LiteralBit32(0),
                        Operand::Decoration(Decoration::Offset),
                        Operand::LiteralBit32(0),
                    ]
        });
        if table_block.class.opcode != Op::TypeStruct
            || !table_member_zero
            || !matches!(
                table_array_def.class.opcode,
                Op::TypeArray | Op::TypeRuntimeArray
            )
            || array_strides.get(table_array) != Some(&8)
        {
            return Ok(None);
        }
        let Some(table_elem) = table_array_def.operands.first().and_then(id) else {
            return Ok(None);
        };
        let int_type = |value, width, signed| {
            global_defs.get(&value).is_some_and(|def| {
                def.class.opcode == Op::TypeInt
                    && def.operands == [Operand::LiteralBit32(width), Operand::LiteralBit32(signed)]
            })
        };
        // Both table forms used by the plugin contain 64-bit entries. Leave
        // older uvec2 tables and other table layouts to the existing path.
        if !int_type(table_elem, 64, 0) {
            return Ok(None);
        }
        let uint = globals
            .iter()
            .find_map(|i| i.result_id.filter(|v| int_type(*v, 32, 0)));
        let Some(uint) = uint else { return Ok(None) };
        let mut roots = BTreeMap::new();
        for var in globals {
            if var.class.opcode != Op::Variable
                || var.operands.first() != Some(&Operand::StorageClass(StorageClass::StorageBuffer))
            {
                continue;
            }
            let root = var.result_id.unwrap();
            let Some(&binding) = bindings_map.get(&root) else {
                continue;
            };
            if binding >= 32 || sets_map.get(&root) != Some(&0) {
                continue;
            }
            let Some(&block) = var
                .result_type
                .and_then(pointee)
                .and_then(|ty| global_defs.get(&ty))
            else {
                continue;
            };
            let [Operand::IdRef(array)] = block.operands.as_slice() else {
                continue;
            };
            let Some(&array_def) = global_defs.get(array) else {
                continue;
            };
            if block.class.opcode != Op::TypeStruct
                || array_def.class.opcode != Op::TypeRuntimeArray
                || array_strides.get(array) != Some(&2)
            {
                continue;
            }
            let Some(&element) = array_def
                .operands
                .first()
                .and_then(id)
                .and_then(|ty| global_defs.get(&ty))
            else {
                continue;
            };
            if !matches!(element.class.opcode, Op::TypeInt | Op::TypeFloat)
                || element.operands.first() != Some(&Operand::LiteralBit32(16))
            {
                continue;
            }
            roots.insert(root, binding);
        }
        if roots.is_empty() {
            return Ok(None);
        }
        let const_zeros: HashSet<u32> = globals
            .iter()
            .filter(|def| {
                def.class.opcode == Op::Constant && def.operands == [Operand::LiteralBit32(0)]
            })
            .filter_map(|def| def.result_id)
            .collect();
        (table_id, storage, table_elem, uint, roots, const_zeros)
    };
    let mut value_types: HashMap<u32, u32> = HashMap::default();
    for instruction in module.all_inst_iter() {
        if let (Some(res), Some(ty)) = (instruction.result_id, instruction.result_type) {
            value_types.insert(res, ty);
        }
    }
    for instruction in module
        .functions
        .iter()
        .flat_map(|function| &function.blocks)
        .flat_map(|block| &block.instructions)
    {
        for (position, operand) in instruction.operands.iter().enumerate() {
            let Some(root) = id(operand).filter(|root| roots.contains_key(root)) else {
                continue;
            };
            let valid = position == 0
                && matches!(
                    instruction.class.opcode,
                    Op::AccessChain | Op::InBoundsAccessChain
                )
                && instruction.operands.len() == 3
                && instruction
                    .operands
                    .get(1)
                    .and_then(id)
                    .is_some_and(|v| const_zeros.contains(&v))
                && instruction
                    .operands
                    .get(2)
                    .and_then(id)
                    .and_then(|v| value_types.get(&v).copied())
                    .is_some_and(|ty| ty == uint || ty == table_elem);
            if !valid {
                roots.remove(&root);
            }
        }
    }
    if roots.is_empty() {
        return Ok(None);
    }

    let globals = &module.types_global_values;

    let mut next = module.header.as_ref().ok_or("no SPIR-V header")?.bound;
    let mut fresh = || {
        let value = next;
        next += 1;
        value
    };
    let boolean = globals
        .iter()
        .find(|i| i.class.opcode == Op::TypeBool)
        .and_then(|i| i.result_id);
    let pointer_args = vec![Operand::StorageClass(storage), Operand::IdRef(table_elem)];
    let mut declarations = Vec::new();
    let pointer = globals
        .iter()
        .find_map(|i| {
            (i.class.opcode == Op::TypePointer && i.operands == pointer_args)
                .then_some(i.result_id)
                .flatten()
        })
        .unwrap_or_else(|| {
            let pointer = fresh();
            declarations.push(Instruction::new(
                Op::TypePointer,
                None,
                Some(pointer),
                pointer_args,
            ));
            pointer
        });
    let boolean = boolean.unwrap_or_else(|| {
        let ty = fresh();
        declarations.push(Instruction::new(Op::TypeBool, None, Some(ty), vec![]));
        ty
    });
    let mut constants: HashMap<u32, u32> = HashMap::default();
    for constant in roots
        .values()
        .copied()
        .chain([0, 1, align_mask, INDEX_LIMIT, OOB_INDEX])
    {
        constants.entry(constant).or_insert_with(|| {
            let result = fresh();
            declarations.push(Instruction::new(
                Op::Constant,
                Some(uint),
                Some(result),
                vec![Operand::LiteralBit32(constant)],
            ));
            result
        });
    }
    let mut emit = |code: &mut Vec<Instruction>, op, ty, operands| {
        let result = fresh();
        code.push(Instruction::new(op, Some(ty), Some(result), operands));
        result
    };
    let u32_id = |value| Operand::IdRef(constants[&value]);
    let mut mask = 0;
    for block in module
        .functions
        .iter_mut()
        .flat_map(|function| &mut function.blocks)
    {
        let mut rewritten = Vec::new();
        for mut instruction in std::mem::take(&mut block.instructions) {
            if let Some(binding) = instruction
                .operands
                .first()
                .and_then(id)
                .and_then(|root| roots.get(&root))
            {
                let r = Operand::IdRef;
                let original = id(&instruction.operands[2]).unwrap();
                let original_type = value_types[&original];
                let (limit, index) = if original_type == uint {
                    (u32_id(INDEX_LIMIT), original)
                } else {
                    let limit = emit(
                        &mut rewritten,
                        Op::UConvert,
                        table_elem,
                        vec![u32_id(INDEX_LIMIT)],
                    );
                    (
                        r(limit),
                        emit(&mut rewritten, Op::UConvert, uint, vec![r(original)]),
                    )
                };
                // Guard the index before narrowing or adding the bias. An
                // excessive index stays out of bounds in the aligned view.
                let valid = emit(
                    &mut rewritten,
                    Op::ULessThan,
                    boolean,
                    vec![r(original), limit],
                );
                let at = emit(
                    &mut rewritten,
                    Op::AccessChain,
                    pointer,
                    vec![r(table_id), u32_id(0), u32_id(*binding)],
                );
                let address = emit(&mut rewritten, Op::Load, table_elem, vec![r(at)]);
                let low = emit(&mut rewritten, Op::UConvert, uint, vec![r(address)]);
                let low = emit(
                    &mut rewritten,
                    Op::BitwiseAnd,
                    uint,
                    vec![r(low), u32_id(align_mask)],
                );
                let bias = emit(
                    &mut rewritten,
                    Op::ShiftRightLogical,
                    uint,
                    vec![r(low), u32_id(1)],
                );
                let adjusted = emit(&mut rewritten, Op::IAdd, uint, vec![r(index), r(bias)]);
                let adjusted = emit(
                    &mut rewritten,
                    Op::Select,
                    uint,
                    vec![r(valid), r(adjusted), u32_id(OOB_INDEX)],
                );
                instruction.class = Instruction::new(Op::AccessChain, None, None, vec![]).class;
                instruction.operands[2] = r(adjusted);
                mask |= 1 << binding;
            }
            rewritten.push(instruction);
        }
        block.instructions = rewritten;
    }
    if mask == 0 {
        return Ok(None);
    }
    module.types_global_values.extend(declarations);
    module.header.as_mut().unwrap().bound = next;
    let words = module.assemble();
    Ok(Some((crate::words_to_le_bytes(&words), mask)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;
    use spirv_tools::{
        assembler::Assembler,
        val::{Validator, ValidatorOptions},
    };

    const REBASE_U32_UBO_TABLE: &str = r#"
OpCapability Shader
OpCapability Int16
OpCapability StorageBuffer16BitAccess
OpCapability Int64
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %src %dst %tab %gid
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %gid BuiltIn GlobalInvocationId
OpDecorate %sarr ArrayStride 2
OpDecorate %sblock Block
OpMemberDecorate %sblock 0 Offset 0
OpDecorate %src DescriptorSet 0
OpDecorate %src Binding 0
OpDecorate %dst DescriptorSet 0
OpDecorate %dst Binding 1
OpDecorate %tarr ArrayStride 8
OpDecorate %tblock Block
OpMemberDecorate %tblock 0 Offset 0
OpDecorate %tab DescriptorSet 0
OpDecorate %tab Binding 640
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%ulong = OpTypeInt 64 0
%ushort = OpTypeInt 16 0
%v3uint = OpTypeVector %uint 3
%pin = OpTypePointer Input %v3uint
%gid = OpVariable %pin Input
%c0 = OpConstant %uint 0
%c64 = OpConstant %uint 64
%sarr = OpTypeRuntimeArray %ushort
%sblock = OpTypeStruct %sarr
%psblock = OpTypePointer StorageBuffer %sblock
%pushort = OpTypePointer StorageBuffer %ushort
%src = OpVariable %psblock StorageBuffer
%dst = OpVariable %psblock StorageBuffer
%tarr = OpTypeArray %ulong %c64
%tblock = OpTypeStruct %tarr
%ptblock = OpTypePointer Uniform %tblock
%tab = OpVariable %ptblock Uniform
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%entry = OpLabel
%g3 = OpLoad %v3uint %gid
%idx = OpCompositeExtract %uint %g3 0
%sp = OpInBoundsAccessChain %pushort %src %c0 %idx
%val = OpLoad %ushort %sp
%dp = OpAccessChain %pushort %dst %c0 %idx
OpStore %dp %val
OpReturn
OpFunctionEnd
"#;

    const REBASE_U64_SSBO_TABLE: &str = r#"
OpCapability Shader
OpCapability Float16
OpCapability StorageBuffer16BitAccess
OpCapability Int64
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf %tab %gid
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %gid BuiltIn GlobalInvocationId
OpDecorate %harr ArrayStride 2
OpDecorate %hblock Block
OpMemberDecorate %hblock 0 Offset 0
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
%ulong = OpTypeInt 64 0
%half = OpTypeFloat 16
%v3uint = OpTypeVector %uint 3
%pin = OpTypePointer Input %v3uint
%gid = OpVariable %pin Input
%c0 = OpConstant %uint 0
%harr = OpTypeRuntimeArray %half
%hblock = OpTypeStruct %harr
%phblock = OpTypePointer StorageBuffer %hblock
%phalf = OpTypePointer StorageBuffer %half
%buf = OpVariable %phblock StorageBuffer
%tarr = OpTypeRuntimeArray %ulong
%tblock = OpTypeStruct %tarr
%ptblock = OpTypePointer StorageBuffer %tblock
%tab = OpVariable %ptblock StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%entry = OpLabel
%g3 = OpLoad %v3uint %gid
%idx32 = OpCompositeExtract %uint %g3 0
%idx64 = OpUConvert %ulong %idx32
%p = OpInBoundsAccessChain %phalf %buf %c0 %idx64
%val = OpLoad %half %p
OpStore %p %val
OpReturn
OpFunctionEnd
"#;

    fn assemble(asm: &str) -> Vec<u8> {
        spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2))
            .assemble(asm, Default::default())
            .expect("assemble test SPIR-V")
            .as_bytes()
            .to_vec()
    }

    fn validate(bytes: &[u8]) {
        let words: Vec<u32> = bytes
            .chunks_exact(4)
            .map(|w| u32::from_le_bytes(w.try_into().unwrap()))
            .collect();
        let mut opts = ValidatorOptions::default();
        opts.scalar_block_layout = true;
        spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2))
            .validate(&words, Some(opts))
            .expect("valid Vulkan 1.2 SPIR-V");
    }

    #[derive(Clone, Copy, Debug)]
    enum Val {
        U32(u32),
        U64(u64),
        Bool(bool),
        TableSlot(u32),
    }

    impl Val {
        fn u32(self) -> u32 {
            match self {
                Val::U32(v) => v,
                other => panic!("expected U32, got {other:?}"),
            }
        }
        fn bool(self) -> bool {
            match self {
                Val::Bool(v) => v,
                other => panic!("expected Bool, got {other:?}"),
            }
        }
    }

    // Evaluates the emitted SPIR-V index-rebasing instructions directly for every
    // StorageBuffer AccessChain in %main, returning (binding, adjusted_u32_index).
    fn eval_rebased_indices(
        bytes: &[u8],
        gid_x: u64,
        table_addrs: &HashMap<u32, u64>,
    ) -> Vec<(u32, u32)> {
        let module = rspirv::dr::load_bytes(bytes).expect("load spv");
        let mut vals: HashMap<u32, Val> = HashMap::new();
        let mut types: HashMap<u32, Instruction> = HashMap::new();
        let mut binding_of: HashMap<u32, u32> = HashMap::new();
        for ann in &module.annotations {
            if ann.class.opcode == Op::Decorate {
                if let [Operand::IdRef(var), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(b)] =
                    ann.operands.as_slice()
                {
                    binding_of.insert(*var, *b);
                }
            }
        }
        for inst in &module.types_global_values {
            if let Some(res) = inst.result_id {
                types.insert(res, inst.clone());
                if inst.class.opcode == Op::Constant {
                    if let Some(Operand::LiteralBit32(v)) = inst.operands.first() {
                        vals.insert(res, Val::U32(*v));
                    }
                }
            }
        }
        let table_id = binding_of
            .iter()
            .find_map(|(&var, &b)| (b == TABLE_BINDING).then_some(var))
            .expect("address table variable");
        let is_u64_ty = |ty: u32| {
            types.get(&ty).is_some_and(|i| {
                i.class.opcode == Op::TypeInt
                    && i.operands == [Operand::LiteralBit32(64), Operand::LiteralBit32(0)]
            })
        };
        let mut out = Vec::new();
        for inst in &module.functions[0].blocks[0].instructions {
            match inst.class.opcode {
                Op::CompositeExtract => {
                    vals.insert(inst.result_id.unwrap(), Val::U32(gid_x as u32));
                }
                Op::UConvert => {
                    let src_id = id(&inst.operands[0]).unwrap();
                    let dst_ty = inst.result_type.unwrap();
                    // Allow testing 64-bit indices > u32::MAX when the test converts %idx32 -> %idx64
                    let v = if is_u64_ty(dst_ty) {
                        match vals[&src_id] {
                            Val::U32(x) => {
                                if src_id == id(&module.functions[0].blocks[0].instructions[1].result_id.map(Operand::IdRef).unwrap()).unwrap()
                                    && gid_x > u32::MAX as u64
                                {
                                    Val::U64(gid_x)
                                } else {
                                    Val::U64(x as u64)
                                }
                            }
                            Val::U64(x) => Val::U64(x),
                            other => panic!("unexpected UConvert src {other:?}"),
                        }
                    } else {
                        match vals[&src_id] {
                            Val::U64(x) => Val::U32(x as u32),
                            Val::U32(x) => Val::U32(x),
                            other => panic!("unexpected UConvert src {other:?}"),
                        }
                    };
                    vals.insert(inst.result_id.unwrap(), v);
                }
                Op::ULessThan => {
                    let a = vals[&id(&inst.operands[0]).unwrap()];
                    let b = vals[&id(&inst.operands[1]).unwrap()];
                    let res = match (a, b) {
                        (Val::U32(x), Val::U32(y)) => x < y,
                        (Val::U64(x), Val::U64(y)) => x < y,
                        other => panic!("mismatched ULessThan {other:?}"),
                    };
                    vals.insert(inst.result_id.unwrap(), Val::Bool(res));
                }
                Op::AccessChain | Op::InBoundsAccessChain => {
                    let base = id(&inst.operands[0]).unwrap();
                    if base == table_id {
                        let slot = vals[&id(&inst.operands[2]).unwrap()].u32();
                        vals.insert(inst.result_id.unwrap(), Val::TableSlot(slot));
                    } else if let Some(&b) = binding_of.get(&base) {
                        assert_eq!(
                            inst.class.opcode,
                            Op::AccessChain,
                            "InBoundsAccessChain must be downgraded to AccessChain"
                        );
                        let idx = vals[&id(&inst.operands[2]).unwrap()].u32();
                        out.push((b, idx));
                    }
                }
                Op::Load => {
                    if let Some(Val::TableSlot(slot)) = vals.get(&id(&inst.operands[0]).unwrap()) {
                        vals.insert(inst.result_id.unwrap(), Val::U64(table_addrs[slot]));
                    }
                }
                Op::BitwiseAnd => {
                    let a = vals[&id(&inst.operands[0]).unwrap()].u32();
                    let b = vals[&id(&inst.operands[1]).unwrap()].u32();
                    vals.insert(inst.result_id.unwrap(), Val::U32(a & b));
                }
                Op::ShiftRightLogical => {
                    let a = vals[&id(&inst.operands[0]).unwrap()].u32();
                    let b = vals[&id(&inst.operands[1]).unwrap()].u32();
                    vals.insert(inst.result_id.unwrap(), Val::U32(a >> b));
                }
                Op::IAdd => {
                    let a = vals[&id(&inst.operands[0]).unwrap()].u32();
                    let b = vals[&id(&inst.operands[1]).unwrap()].u32();
                    vals.insert(inst.result_id.unwrap(), Val::U32(a.wrapping_add(b)));
                }
                Op::Select => {
                    let c = vals[&id(&inst.operands[0]).unwrap()].bool();
                    let t = vals[&id(&inst.operands[1]).unwrap()].u32();
                    let f = vals[&id(&inst.operands[2]).unwrap()].u32();
                    vals.insert(inst.result_id.unwrap(), Val::U32(if c { t } else { f }));
                }
                _ => {}
            }
        }
        out
    }

    #[test]
    fn align4_rebases_offset2_and_keeps_aligned_offsets_untouched() {
        let spv = assemble(REBASE_U32_UBO_TABLE);
        validate(&spv);
        let (rebased, mask) = rebase_with_align(&spv, 4)
            .expect("rebase align=4")
            .expect("bindings 0 and 1 rebased");
        validate(&rebased);
        assert_eq!(mask, 0b11);

        let base = 0x1000_0000_0000_0000u64;
        // ANV align=4: offset 2 rebases onto descriptor offset 0 (+1 element),
        // while offset 4 stays at descriptor offset 4 (+0 elements — NO +2 corruption!),
        // and offset 6 rebases onto descriptor offset 4 (+1 element).
        for (src_off, dst_off) in [(0u64, 0u64), (2, 0), (0, 2), (2, 2), (4, 6), (6, 4), (8, 12)] {
            let addrs = HashMap::from([(0, base + src_off), (1, base + dst_off)]);
            for i in [0u64, 1, 7, 1023] {
                let got = eval_rebased_indices(&rebased, i, &addrs);
                let src_desc = base + (src_off & !3);
                let dst_desc = base + (dst_off & !3);
                assert_eq!(got.len(), 2);
                assert_eq!(got[0].0, 0);
                assert_eq!(got[1].0, 1);
                // Aligned offsets (0, 4, 8, 12) must add zero bias.
                if src_off % 4 == 0 {
                    assert_eq!(got[0].1, i as u32, "aligned offset {src_off} untouched");
                }
                if dst_off % 4 == 0 {
                    assert_eq!(got[1].1, i as u32, "aligned offset {dst_off} untouched");
                }
                // Effective GPU byte address matches base + offset + 2 * i.
                assert_eq!(src_desc + (got[0].1 as u64) * 2, base + src_off + 2 * i);
                assert_eq!(dst_desc + (got[1].1 as u64) * 2, base + dst_off + 2 * i);
            }
        }
    }

    #[test]
    fn align16_rebases_offsets_2_4_6_through_14_and_keeps_aligned_untouched() {
        let spv = assemble(REBASE_U32_UBO_TABLE);
        validate(&spv);
        let (rebased, mask) = rebase_with_align(&spv, 16)
            .expect("rebase align=16")
            .expect("bindings 0 and 1 rebased");
        validate(&rebased);
        assert_eq!(mask, 0b11);
        // Repeated calls with align=16 are deterministic byte-for-byte.
        assert_eq!(
            rebase_with_align(&spv, 16).unwrap().unwrap(),
            (rebased.clone(), mask)
        );

        let base = 0x2000_0000_0000_0000u64;
        for src_off in [0u64, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22] {
            for dst_off in [0u64, 2, 4, 6, 14, 16] {
                let addrs = HashMap::from([(0, base + src_off), (1, base + dst_off)]);
                let i = 13u64;
                let got = eval_rebased_indices(&rebased, i, &addrs);
                let src_desc = base + (src_off & !15);
                let dst_desc = base + (dst_off & !15);
                if src_off % 16 == 0 {
                    assert_eq!(got[0].1, i as u32);
                }
                if dst_off % 16 == 0 {
                    assert_eq!(got[1].1, i as u32);
                }
                assert_eq!(src_desc + (got[0].1 as u64) * 2, base + src_off + 2 * i);
                assert_eq!(dst_desc + (got[1].1 as u64) * 2, base + dst_off + 2 * i);
            }
        }
    }

    #[test]
    fn align8_works_and_small_or_invalid_alignments_are_handled() {
        let spv = assemble(REBASE_U32_UBO_TABLE);
        let (rebased, mask) = rebase_with_align(&spv, 8).unwrap().unwrap();
        validate(&rebased);
        assert_eq!(mask, 0b11);
        let base = 0x3000_0000u64;
        for off in [0u64, 2, 4, 6, 8, 10] {
            let addrs = HashMap::from([(0, base + off), (1, base)]);
            let got = eval_rebased_indices(&rebased, 5, &addrs);
            assert_eq!((base + (off & !7)) + (got[0].1 as u64) * 2, base + off + 10);
        }

        // align <= 2 needs no rebasing at all (every 16-bit offset is already aligned).
        assert_eq!(rebase_with_align(&spv, 1).unwrap(), None);
        assert_eq!(rebase_with_align(&spv, 2).unwrap(), None);

        // Non-power-of-two, zero, or > 16 alignments are rejected.
        for bad in [0u32, 3, 5, 6, 12, 32, 64, u32::MAX] {
            assert!(
                rebase_with_align(&spv, bad).is_err(),
                "align={bad} must return Err"
            );
        }
    }

    #[test]
    fn out_of_bounds_32bit_and_64bit_indices_stay_out_of_bounds() {
        // 32-bit index near u32::MAX / INDEX_LIMIT must not wrap into the start of the buffer.
        let spv32 = assemble(REBASE_U32_UBO_TABLE);
        let (rebased32, _) = rebase_with_align(&spv32, 4).unwrap().unwrap();
        let addrs = HashMap::from([(0, 0x10002u64), (1, 0x10002u64)]);
        assert_eq!(
            eval_rebased_indices(&rebased32, (INDEX_LIMIT - 1) as u64, &addrs)[0].1,
            INDEX_LIMIT
        );
        for oob in [INDEX_LIMIT as u64, 0x8000_0000, 0xffff_fffe, 0xffff_ffff] {
            assert_eq!(
                eval_rebased_indices(&rebased32, oob, &addrs)[0].1,
                OOB_INDEX,
                "u32 OOB index {oob:#x} must clamp to OOB_INDEX"
            );
        }

        // 64-bit index on float16 buffer + StorageBuffer table (NVMTL_TABLE_SSBO=1 form).
        let spv64 = assemble(REBASE_U64_SSBO_TABLE);
        validate(&spv64);
        let (rebased64, mask) = rebase_with_align(&spv64, 4).unwrap().unwrap();
        validate(&rebased64);
        assert_eq!(mask, 1 << 3);
        let addrs64 = HashMap::from([(3, 0x40006u64)]);
        assert_eq!(eval_rebased_indices(&rebased64, 9, &addrs64), vec![(3, 10)]);
        for oob64 in [
            INDEX_LIMIT as u64,
            0x1_0000_0000u64,
            0x1_0000_0002u64,
            u64::MAX,
        ] {
            assert_eq!(
                eval_rebased_indices(&rebased64, oob64, &addrs64),
                vec![(3, OOB_INDEX)],
                "u64 OOB index {oob64:#x} must clamp to OOB_INDEX before narrowing"
            );
        }
    }

    #[test]
    fn rejects_non_16bit_buffers_bad_stride_and_unsupported_uses() {
        // 32-bit storage buffer (u32, ArrayStride 4) -> untouched (Ok(None)).
        let u32_buf = REBASE_U32_UBO_TABLE
            .replace("OpCapability Int16\nOpCapability StorageBuffer16BitAccess\n", "")
            .replace("OpDecorate %sarr ArrayStride 2", "OpDecorate %sarr ArrayStride 4")
            .replace("%ushort = OpTypeInt 16 0\n", "")
            .replace("%ushort", "%uint")
            .replace("%pushort", "%puint");
        let spv = assemble(&u32_buf);
        validate(&spv);
        assert_eq!(rebase_with_align(&spv, 4).unwrap(), None);
        assert_eq!(rebase_with_align(&spv, 16).unwrap(), None);

        // 16-bit element with non-2 stride (ArrayStride 4) -> untouched.
        let bad_stride =
            REBASE_U32_UBO_TABLE.replace("OpDecorate %sarr ArrayStride 2", "OpDecorate %sarr ArrayStride 4");
        let spv_stride = assemble(&bad_stride);
        assert_eq!(rebase_with_align(&spv_stride, 4).unwrap(), None);

        // Buffer used by OpArrayLength -> excluded from rebasing.
        let with_array_len = REBASE_U32_UBO_TABLE.replace(
            "%val = OpLoad %ushort %sp",
            "%len = OpArrayLength %uint %src 0\n%val = OpLoad %ushort %sp",
        );
        let spv_len = assemble(&with_array_len);
        validate(&spv_len);
        let (rebased_len, mask_len) = rebase_with_align(&spv_len, 4).unwrap().unwrap();
        validate(&rebased_len);
        assert_eq!(mask_len, 1 << 1, "src with OpArrayLength excluded; dst still rebased");

        // Signed 32-bit index -> excluded from rebasing (must not mismatch OpULessThan types).
        let signed_idx = REBASE_U32_UBO_TABLE
            .replace("%uint = OpTypeInt 32 0", "%uint = OpTypeInt 32 0\n%sint = OpTypeInt 32 1")
            .replace(
                "%sp = OpInBoundsAccessChain %pushort %src %c0 %idx",
                "%sidx = OpBitcast %sint %idx\n%sp = OpInBoundsAccessChain %pushort %src %c0 %sidx",
            );
        let spv_signed = assemble(&signed_idx);
        validate(&spv_signed);
        let (rebased_signed, mask_signed) = rebase_with_align(&spv_signed, 4).unwrap().unwrap();
        validate(&rebased_signed);
        assert_eq!(mask_signed, 1 << 1, "src with signed index excluded; dst still rebased");

        // Module without binding-640 address table -> untouched.
        let no_table = REBASE_U32_UBO_TABLE.replace(
            "OpDecorate %tab Binding 640",
            "OpDecorate %tab Binding 10",
        );
        let spv_notab = assemble(&no_table);
        assert_eq!(rebase_with_align(&spv_notab, 4).unwrap(), None);

        // Older uvec2 address table -> untouched.
        let uvec2_table = REBASE_U32_UBO_TABLE
            .replace(
                "%v3uint = OpTypeVector %uint 3",
                "%v2uint = OpTypeVector %uint 2\n%v3uint = OpTypeVector %uint 3",
            )
            .replace("%tarr = OpTypeArray %ulong %c64", "%tarr = OpTypeArray %v2uint %c64");
        let spv_uvec2 = assemble(&uvec2_table);
        validate(&spv_uvec2);
        assert_eq!(rebase_with_align(&spv_uvec2, 4).unwrap(), None);
    }

    #[test]
    fn ffi_exports_handle_align4_align16_noop_and_errors() {
        let spv = assemble(REBASE_U32_UBO_TABLE);
        let (mut out, mut out_len, mut mask) = (std::ptr::null_mut(), 0usize, 0u32);
        let rc = unsafe {
            crate::nvmtl_rebase_storage16_align(
                spv.as_ptr(),
                spv.len(),
                4,
                &mut out,
                &mut out_len,
                &mut mask,
            )
        };
        assert_eq!(rc, 0);
        assert!(!out.is_null() && out_len > 0 && mask == 0b11);
        let slice = unsafe { std::slice::from_raw_parts(out, out_len) };
        validate(slice);
        crate::nvmtl_translate_free(out, out_len);

        // Upstream 5-arg wrapper defaults to align=16.
        let (mut out16, mut len16, mut mask16) = (std::ptr::null_mut(), 0usize, 0u32);
        let rc16 = unsafe {
            crate::nvmtl_rebase_storage16(
                spv.as_ptr(),
                spv.len(),
                &mut out16,
                &mut len16,
                &mut mask16,
            )
        };
        assert_eq!(rc16, 0);
        assert_eq!(mask16, 0b11);
        crate::nvmtl_translate_free(out16, len16);

        // align=2 -> returns 1 (no-op) with zeroed outputs.
        let (mut out_noop, mut len_noop, mut mask_noop) = (std::ptr::null_mut(), 99usize, 0xffu32);
        let rc_noop = unsafe {
            crate::nvmtl_rebase_storage16_align(
                spv.as_ptr(),
                spv.len(),
                2,
                &mut out_noop,
                &mut len_noop,
                &mut mask_noop,
            )
        };
        assert_eq!(rc_noop, 1);
        assert!(out_noop.is_null() && len_noop == 0 && mask_noop == 0);

        // Invalid align / null args -> returns -1.
        assert_eq!(
            unsafe {
                crate::nvmtl_rebase_storage16_align(
                    spv.as_ptr(),
                    spv.len(),
                    32,
                    &mut out_noop,
                    &mut len_noop,
                    &mut mask_noop,
                )
            },
            -1
        );
        assert_eq!(
            unsafe {
                crate::nvmtl_rebase_storage16_align(
                    std::ptr::null(),
                    0,
                    4,
                    &mut out_noop,
                    &mut len_noop,
                    &mut mask_noop,
                )
            },
            -1
        );
    }

    // End-to-end Metal AIR -> SPIR-V -> address lowering -> Uniform address table ->
    // storage_offset::rebase_with_align for both Intel ANV (align=4) and NVK (align=16).
    const AIR_REWRITE_U16_KERNEL: &str = r#"
target datalayout = "e-p:64:64:64"
target triple = "air64-apple-macosx14.0.0"

define void @rewrite(ptr addrspace(1) %src, ptr addrspace(1) %dst, ptr addrspace(2) %n_ptr, i32 %tid) local_unnamed_addr #0 {
entry:
  %n = load i32, ptr addrspace(2) %n_ptr, align 4
  %ok = icmp ult i32 %tid, %n
  br i1 %ok, label %body, label %exit

body:
  %idx = zext i32 %tid to i64
  %sp = getelementptr inbounds i16, ptr addrspace(1) %src, i64 %idx
  %val = load i16, ptr addrspace(1) %sp, align 2
  %dp = getelementptr inbounds i16, ptr addrspace(1) %dst, i64 %idx
  store i16 %val, ptr addrspace(1) %dp, align 2
  br label %exit

exit:
  ret void
}

attributes #0 = { nounwind }

!air.kernel = !{!0}
!0 = !{ptr @rewrite, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 2, !"air.arg_type_align_size", i32 2, !"air.arg_type_name", !"ushort", !"air.arg_name", !"src"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 2, !"air.arg_type_align_size", i32 2, !"air.arg_type_name", !"ushort", !"air.arg_name", !"dst"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"n"}
!6 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"tid"}
"#;

    #[test]
    fn end_to_end_metal_air_ushort_kernel_rebases_and_validates_for_anv_and_nvk() {
        let spv = crate::translate_one(AIR_REWRITE_U16_KERNEL, metal2vulkan::passes::Stage::Kernel)
            .expect("translate ushort kernel AIR");
        let lowered = crate::buffer_addresses::lower(&spv).expect("lower buffer addresses");
        let ubo = crate::table_ubo::convert(&lowered).expect("convert address table to Uniform");
        validate(&ubo);

        for align in [4u32, 16u32] {
            let (rebased, mask) = rebase_with_align(&ubo, align)
                .expect("rebase lowered kernel")
                .expect("src (0) and dst (1) rebased");
            validate(&rebased);
            assert_eq!(mask, 0b11, "align={align}: bindings 0 and 1 must be rebased");
            assert_eq!(
                rebase_with_align(&ubo, align).unwrap().unwrap().0,
                rebased,
                "align={align}: output must be deterministic"
            );
        }
    }
}

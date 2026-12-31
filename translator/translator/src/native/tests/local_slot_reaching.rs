use super::*;
use crate::passes::Stage;
use crate::reflect::{ResourceKind, ShaderReflection};
use crate::slot_reaching::slots_overlap;
use crate::tools;
use spirv::Capability;

fn const_u32_map(module: &Module) -> HashMap<Word, u32> {
    let mut out = HashMap::default();
    let int_types: HashSet<Word> = module
        .types_global_values
        .iter()
        .filter(|inst| inst.class.opcode == Op::TypeInt)
        .filter_map(|inst| inst.result_id)
        .collect();
    for inst in &module.types_global_values {
        let Some(id) = inst.result_id else {
            continue;
        };
        match inst.class.opcode {
            Op::ConstantNull if inst.result_type.is_some_and(|ty| int_types.contains(&ty)) => {
                out.insert(id, 0);
            }
            Op::Constant if inst.result_type.is_some_and(|ty| int_types.contains(&ty)) => {
                if let Some(Operand::LiteralBit32(val)) = inst.operands.first() {
                    out.insert(id, *val);
                }
            }
            _ => {}
        }
    }
    out
}

fn binding_map(module: &Module) -> HashMap<Word, u32> {
    let mut out = HashMap::default();
    for inst in &module.annotations {
        if inst.class.opcode != Op::Decorate {
            continue;
        }
        if let [Operand::IdRef(target), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(binding)] =
            inst.operands.as_slice()
        {
            out.insert(*target, *binding);
        }
    }
    out
}

fn entry_function(module: &Module) -> &crate::spirv_module::Function {
    let entry_id = module
        .entry_points
        .first()
        .and_then(|inst| match inst.operands.get(1) {
            Some(Operand::IdRef(id)) => Some(*id),
            _ => None,
        });
    if let Some(id) = entry_id {
        if let Some(func) = module
            .functions
            .iter()
            .find(|f| f.def.as_ref().and_then(|d| d.result_id) == Some(id))
        {
            return func;
        }
    }
    module.functions.first().expect("entry function")
}

fn resolve_var_root_and_path(
    mut ptr: Word,
    defs: &HashMap<Word, &crate::spirv_module::Instruction>,
    consts: &HashMap<Word, u32>,
) -> (Word, Option<Vec<u32>>) {
    let mut rev_chunks: Vec<Option<Vec<u32>>> = Vec::new();
    for _ in 0..32 {
        let Some(inst) = defs.get(&ptr) else {
            break;
        };
        match inst.class.opcode {
            Op::AccessChain | Op::InBoundsAccessChain => {
                let Some(Operand::IdRef(base)) = inst.operands.first() else {
                    break;
                };
                let chunk = inst.operands[1..]
                    .iter()
                    .map(|op| match op {
                        Operand::IdRef(id) => consts.get(id).copied(),
                        Operand::LiteralBit32(v) => Some(*v),
                        _ => None,
                    })
                    .collect::<Option<Vec<_>>>();
                rev_chunks.push(chunk);
                ptr = *base;
            }
            Op::PtrAccessChain | Op::InBoundsPtrAccessChain => {
                let Some(Operand::IdRef(base)) = inst.operands.first() else {
                    break;
                };
                rev_chunks.push(None);
                ptr = *base;
            }
            Op::CopyObject | Op::Bitcast => {
                let Some(Operand::IdRef(base)) = inst.operands.first() else {
                    break;
                };
                ptr = *base;
            }
            _ => break,
        }
    }
    let mut full = Some(Vec::new());
    for chunk in rev_chunks.into_iter().rev() {
        match (&mut full, chunk) {
            (Some(acc), Some(indices)) => acc.extend(indices),
            _ => full = None,
        }
    }
    (ptr, full)
}

fn ptr_reaches_convert_u_to_ptr(
    mut ptr: Word,
    defs: &HashMap<Word, &crate::spirv_module::Instruction>,
) -> bool {
    for _ in 0..16 {
        let Some(inst) = defs.get(&ptr) else {
            return false;
        };
        match inst.class.opcode {
            Op::ConvertUToPtr => return true,
            Op::AccessChain
            | Op::InBoundsAccessChain
            | Op::PtrAccessChain
            | Op::InBoundsPtrAccessChain
            | Op::CopyObject
            | Op::Bitcast => {
                let Some(Operand::IdRef(base)) = inst.operands.first() else {
                    return false;
                };
                ptr = *base;
            }
            _ => return false,
        }
    }
    false
}

/// Follows the pointer in the emitted SPIR-V backward from the final buffer element load
/// that feeds the store into `out_binding`, returning every input buffer location/binding
/// reachable from that final load (through both `BufferAddressTable` BDA addresses + local
/// `OpVariable Function` stores and direct logical `StorageBuffer` bindings).
fn reachable_buffer_locations_from_final_load(
    spv: &[u8],
    reflection: &ShaderReflection,
    out_binding: u32,
) -> HashSet<u32> {
    let module = load_bytes(spv).expect("load spv");
    let consts = const_u32_map(&module);
    let bindings = binding_map(&module);
    let table_binding = reflection
        .bindings
        .iter()
        .find(|b| b.kind == ResourceKind::BufferAddressTable)
        .and_then(|b| b.descriptor.map(|d| d.binding));
    let table_var = table_binding.and_then(|tb| {
        bindings
            .iter()
            .find_map(|(&var, &binding)| (binding == tb).then_some(var))
    });
    let out_var = bindings
        .iter()
        .find_map(|(&var, &binding)| (binding == out_binding).then_some(var))
        .expect("output storage buffer variable");

    let bda_load_helpers: HashSet<Word> = module
        .functions
        .iter()
        .filter_map(|func| {
            let id = func.def.as_ref()?.result_id?;
            let loads_psb = func.blocks.iter().any(|block| {
                block
                    .instructions
                    .iter()
                    .any(|inst| inst.class.opcode == Op::ConvertUToPtr)
            });
            loads_psb.then_some(id)
        })
        .collect();

    let entry = entry_function(&module);
    let mut defs: HashMap<Word, &crate::spirv_module::Instruction> = HashMap::default();
    let mut function_vars: HashSet<Word> = HashSet::default();
    let mut local_stores: HashMap<Word, Vec<(Option<Vec<u32>>, Word)>> = HashMap::default();
    for block in &entry.blocks {
        for inst in &block.instructions {
            if let Some(id) = inst.result_id {
                defs.insert(id, inst);
            }
            if inst.class.opcode == Op::Variable
                && inst.operands.first() == Some(&Operand::StorageClass(StorageClass::Function))
            {
                if let Some(id) = inst.result_id {
                    function_vars.insert(id);
                }
            }
        }
    }
    for block in &entry.blocks {
        for inst in &block.instructions {
            if inst.class.opcode != Op::Store {
                continue;
            }
            let (Some(Operand::IdRef(dst)), Some(Operand::IdRef(val))) =
                (inst.operands.first(), inst.operands.get(1))
            else {
                continue;
            };
            let (root, path) = resolve_var_root_and_path(*dst, &defs, &consts);
            if function_vars.contains(&root) {
                local_stores.entry(root).or_default().push((path, *val));
            }
        }
    }

    // Phase 1: locate pointer/address roots of the final load(s) feeding the store into `out_var`.
    let mut scalar_worklist: Vec<Word> = Vec::new();
    for block in &entry.blocks {
        for inst in &block.instructions {
            if inst.class.opcode != Op::Store {
                continue;
            }
            let (Some(Operand::IdRef(dst)), Some(Operand::IdRef(val))) =
                (inst.operands.first(), inst.operands.get(1))
            else {
                continue;
            };
            let (root, _) = resolve_var_root_and_path(*dst, &defs, &consts);
            if root == out_var {
                scalar_worklist.push(*val);
            }
        }
    }
    assert!(
        !scalar_worklist.is_empty(),
        "expected an OpStore into output buffer binding {out_binding}"
    );

    let mut scalar_seen: HashSet<Word> = HashSet::default();
    let mut pointer_worklist: Vec<Word> = Vec::new();
    while let Some(id) = scalar_worklist.pop() {
        if !scalar_seen.insert(id) {
            continue;
        }
        let Some(inst) = defs.get(&id) else {
            continue;
        };
        match inst.class.opcode {
            Op::FunctionCall => {
                if let Some(Operand::IdRef(callee)) = inst.operands.first() {
                    if bda_load_helpers.contains(callee) {
                        for op in inst.operands.iter().skip(1) {
                            if let Operand::IdRef(arg) = op {
                                pointer_worklist.push(*arg);
                            }
                        }
                        continue;
                    }
                }
                for op in inst.operands.iter().skip(1) {
                    if let Operand::IdRef(arg) = op {
                        scalar_worklist.push(*arg);
                    }
                }
            }
            Op::Load => {
                if let Some(Operand::IdRef(ptr)) = inst.operands.first() {
                    if ptr_reaches_convert_u_to_ptr(*ptr, &defs) {
                        pointer_worklist.push(*ptr);
                        continue;
                    }
                    let (root, path) = resolve_var_root_and_path(*ptr, &defs, &consts);
                    if bindings.get(&root).is_some_and(|&b| {
                        b != out_binding && table_binding != Some(b)
                    }) {
                        pointer_worklist.push(*ptr);
                        continue;
                    }
                    if function_vars.contains(&root) {
                        if let Some(stores) = local_stores.get(&root) {
                            for (store_path, val) in stores {
                                let matches = match (&path, store_path) {
                                    (Some(lp), Some(sp)) => slots_overlap(lp, sp),
                                    _ => true,
                                };
                                if matches {
                                    scalar_worklist.push(*val);
                                }
                            }
                        }
                    }
                }
            }
            Op::Phi => {
                for pair in inst.operands.chunks_exact(2) {
                    if let Operand::IdRef(val) = pair[0] {
                        scalar_worklist.push(val);
                    }
                }
            }
            Op::Select => {
                for op in inst.operands.iter().skip(1).take(2) {
                    if let Operand::IdRef(arm) = op {
                        scalar_worklist.push(*arm);
                    }
                }
            }
            _ => {
                for op in &inst.operands {
                    if let Operand::IdRef(arg) = op {
                        scalar_worklist.push(*arg);
                    }
                }
            }
        }
    }
    assert!(
        !pointer_worklist.is_empty(),
        "expected final load pointer/address feeding output store"
    );

    // Phase 2: walk backward from the final load's pointer/address to every reachable buffer.
    let mut found_buffers: HashSet<u32> = HashSet::default();
    let mut ptr_seen: HashSet<Word> = HashSet::default();
    while let Some(id) = pointer_worklist.pop() {
        if !ptr_seen.insert(id) {
            continue;
        }
        if let Some(&binding) = bindings.get(&id) {
            if binding != out_binding && table_binding != Some(binding) {
                found_buffers.insert(binding);
            }
            continue;
        }
        let Some(inst) = defs.get(&id) else {
            continue;
        };
        match inst.class.opcode {
            Op::Load => {
                let Some(Operand::IdRef(ptr)) = inst.operands.first() else {
                    continue;
                };
                let (root, path) = resolve_var_root_and_path(*ptr, &defs, &consts);
                if table_var == Some(root) {
                    // BufferAddressTable access chain: [0 (member), location, component]
                    if let Some(indices) = path.as_deref() {
                        if let Some(&location) = indices.get(1) {
                            found_buffers.insert(location);
                        }
                    }
                    continue;
                }
                if let Some(&binding) = bindings.get(&root) {
                    if binding != out_binding && table_binding != Some(binding) {
                        found_buffers.insert(binding);
                    }
                    continue;
                }
                if function_vars.contains(&root) {
                    if let Some(stores) = local_stores.get(&root) {
                        for (store_path, val) in stores {
                            let matches = match (&path, store_path) {
                                (Some(lp), Some(sp)) => slots_overlap(lp, sp),
                                _ => true,
                            };
                            if matches {
                                pointer_worklist.push(*val);
                            }
                        }
                    }
                }
            }
            Op::AccessChain
            | Op::InBoundsAccessChain
            | Op::PtrAccessChain
            | Op::InBoundsPtrAccessChain
            | Op::ConvertUToPtr
            | Op::ConvertPtrToU
            | Op::CopyObject
            | Op::Bitcast
            | Op::UConvert
            | Op::SConvert => {
                if let Some(Operand::IdRef(base)) = inst.operands.first() {
                    pointer_worklist.push(*base);
                }
            }
            Op::Phi => {
                for pair in inst.operands.chunks_exact(2) {
                    if let Operand::IdRef(val) = pair[0] {
                        pointer_worklist.push(val);
                    }
                }
            }
            Op::Select => {
                for op in inst.operands.iter().skip(1).take(2) {
                    if let Operand::IdRef(arm) = op {
                        pointer_worklist.push(*arm);
                    }
                }
            }
            Op::FunctionCall => {
                for op in inst.operands.iter().skip(1) {
                    if let Operand::IdRef(arg) = op {
                        pointer_worklist.push(*arg);
                    }
                }
            }
            Op::IAdd
            | Op::ISub
            | Op::IMul
            | Op::BitwiseOr
            | Op::BitwiseAnd
            | Op::ShiftLeftLogical
            | Op::ShiftRightLogical
            | Op::CompositeConstruct
            | Op::CompositeExtract => {
                for op in &inst.operands {
                    if let Operand::IdRef(arg) = op {
                        pointer_worklist.push(*arg);
                    }
                }
            }
            _ => {}
        }
    }

    found_buffers
}

fn has_physical_storage_buffer_capability(spv: &[u8]) -> bool {
    let module = load_bytes(spv).expect("load spv");
    module.capabilities.iter().any(|inst| {
        inst.class.opcode == Op::Capability
            && inst.operands.first()
                == Some(&Operand::Capability(
                    Capability::PhysicalStorageBufferAddresses,
                ))
    })
}

fn assert_metadata_and_translated_bda_agree(ll: &str, translated: &ShaderReflection) {
    let tables = |r: &ShaderReflection| {
        r.bindings
            .iter()
            .filter(|b| b.kind == ResourceKind::BufferAddressTable)
            .map(|b| b.descriptor.unwrap().binding)
            .collect::<Vec<_>>()
    };
    let metadata =
        crate::reflect_sanitized(ll, Stage::Kernel, Default::default()).expect("reflect");
    assert!(
        !tables(translated).is_empty(),
        "expected BufferAddressTable in translated reflection"
    );
    assert_eq!(tables(&metadata), tables(translated));
}

const KERNEL_META: &str = r#"
!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11, !12, !13}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"a"}
!11 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"b"}
!12 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!13 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
"#;

#[test]
fn local_slot_two_branch_constant_index_reaches_both_buffers() {
    let ll = format!(
        r#"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
define void @k(ptr addrspace(2) %a, ptr addrspace(2) %b, ptr addrspace(1) %out, i32 %i) {{
entry:
  %alloca0 = alloca [2 x ptr addrspace(2)], align 8
  %v1 = getelementptr inbounds [2 x ptr addrspace(2)], ptr %alloca0, i64 0, i64 0
  %v2 = getelementptr inbounds [2 x ptr addrspace(2)], ptr %alloca0, i64 0, i64 1
  %cond = trunc i32 %i to i1
  br i1 %cond, label %fillA, label %fillB
fillA:
  %v6 = getelementptr inbounds float, ptr addrspace(2) %a, i64 6
  store ptr addrspace(2) %v6, ptr %v1, align 8
  %v8 = getelementptr inbounds float, ptr addrspace(2) %b, i64 7
  store ptr addrspace(2) %v8, ptr %v2, align 8
  br label %filled
fillB:
  %v12 = getelementptr inbounds float, ptr addrspace(2) %b, i64 6
  store ptr addrspace(2) %v12, ptr %v1, align 8
  %v14 = getelementptr inbounds float, ptr addrspace(2) %a, i64 7
  store ptr addrspace(2) %v14, ptr %v2, align 8
  br label %filled
filled:
  %v18 = load ptr addrspace(2), ptr %v2, align 8
  %v19 = getelementptr inbounds i16, ptr addrspace(2) %v18, i64 8
  %v20 = getelementptr inbounds float, ptr addrspace(2) %v19, i64 3
  %v21 = load i8, ptr addrspace(2) %v20, align 1
  %res = zext i8 %v21 to i32
  store i32 %res, ptr addrspace(1) %out, align 4
  ret void
}}
{KERNEL_META}"#
    );
    let tmp = std::path::Path::new("");
    let (spv, reflection) =
        crate::translate_sanitized_native_reflected(&ll, Stage::Kernel, tmp, Default::default())
            .expect("two-branch constant-index local table must translate via BDA retry");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val two-branch constant index");
    assert_metadata_and_translated_bda_agree(&ll, &reflection);
    let reachable = reachable_buffer_locations_from_final_load(&spv, &reflection, 2);
    assert!(
        reachable.contains(&0) && reachable.contains(&1),
        "both buffers 0 and 1 must be reachable from the final load; got {reachable:?}"
    );
}

#[test]
fn local_slot_two_branch_dynamic_index_reaches_both_buffers() {
    let ll = format!(
        r#"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
define void @k(ptr addrspace(2) %a, ptr addrspace(2) %b, ptr addrspace(1) %out, i32 %i) {{
entry:
  %alloca0 = alloca [2 x ptr addrspace(2)], align 8
  %v1 = getelementptr inbounds [2 x ptr addrspace(2)], ptr %alloca0, i64 0, i64 0
  %v2 = getelementptr inbounds [2 x ptr addrspace(2)], ptr %alloca0, i64 0, i64 1
  %cond = trunc i32 %i to i1
  br i1 %cond, label %fillA, label %fillB
fillA:
  %v6 = getelementptr inbounds float, ptr addrspace(2) %a, i64 6
  store ptr addrspace(2) %v6, ptr %v1, align 8
  %v8 = getelementptr inbounds float, ptr addrspace(2) %b, i64 7
  store ptr addrspace(2) %v8, ptr %v2, align 8
  br label %filled
fillB:
  %v12 = getelementptr inbounds float, ptr addrspace(2) %b, i64 6
  store ptr addrspace(2) %v12, ptr %v1, align 8
  %v14 = getelementptr inbounds float, ptr addrspace(2) %a, i64 7
  store ptr addrspace(2) %v14, ptr %v2, align 8
  br label %filled
filled:
  %idx32 = and i32 %i, 1
  %idx64 = zext i32 %idx32 to i64
  %slot = getelementptr inbounds [2 x ptr addrspace(2)], ptr %alloca0, i64 0, i64 %idx64
  %p = load ptr addrspace(2), ptr %slot, align 8
  %val = load float, ptr addrspace(2) %p, align 4
  %res = bitcast float %val to i32
  store i32 %res, ptr addrspace(1) %out, align 4
  ret void
}}
{KERNEL_META}"#
    );
    let tmp = std::path::Path::new("");
    let (spv, reflection) =
        crate::translate_sanitized_native_reflected(&ll, Stage::Kernel, tmp, Default::default())
            .expect("two-branch dynamic-index local table must translate via BDA retry");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val two-branch dynamic index");
    assert_metadata_and_translated_bda_agree(&ll, &reflection);
    let reachable = reachable_buffer_locations_from_final_load(&spv, &reflection, 2);
    assert!(
        reachable.contains(&0) && reachable.contains(&1),
        "both buffers 0 and 1 must be reachable from the final dynamic load; got {reachable:?}"
    );
}

#[test]
fn local_slot_struct_on_stack_two_branches_reaches_both_buffers() {
    let ll = format!(
        r#"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
%Cursor = type {{ ptr addrspace(2), i32 }}
define void @k(ptr addrspace(2) %a, ptr addrspace(2) %b, ptr addrspace(1) %out, i32 %i) {{
entry:
  %cur = alloca %Cursor, align 8
  %pfield = getelementptr inbounds %Cursor, ptr %cur, i64 0, i32 0
  %nfield = getelementptr inbounds %Cursor, ptr %cur, i64 0, i32 1
  %cond = trunc i32 %i to i1
  br i1 %cond, label %fillA, label %fillB
fillA:
  %pa = getelementptr inbounds float, ptr addrspace(2) %a, i64 4
  store ptr addrspace(2) %pa, ptr %pfield, align 8
  store i32 1, ptr %nfield, align 4
  br label %filled
fillB:
  %pb = getelementptr inbounds float, ptr addrspace(2) %b, i64 5
  store ptr addrspace(2) %pb, ptr %pfield, align 8
  store i32 2, ptr %nfield, align 4
  br label %filled
filled:
  %p = load ptr addrspace(2), ptr %pfield, align 8
  %n = load i32, ptr %nfield, align 4
  %n64 = zext i32 %n to i64
  %q = getelementptr inbounds float, ptr addrspace(2) %p, i64 %n64
  %val = load float, ptr addrspace(2) %q, align 4
  %res = bitcast float %val to i32
  store i32 %res, ptr addrspace(1) %out, align 4
  ret void
}}
{KERNEL_META}"#
    );
    let tmp = std::path::Path::new("");
    let (spv, reflection) =
        crate::translate_sanitized_native_reflected(&ll, Stage::Kernel, tmp, Default::default())
            .expect("struct-on-stack two-branch kernel must translate via BDA retry");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val struct on stack");
    assert_metadata_and_translated_bda_agree(&ll, &reflection);
    let reachable = reachable_buffer_locations_from_final_load(&spv, &reflection, 2);
    assert!(
        reachable.contains(&0) && reachable.contains(&1),
        "both buffers 0 and 1 must be reachable from the struct-on-stack load; got {reachable:?}"
    );
}

#[test]
fn local_slot_loop_write_back_reaches_both_buffers() {
    let ll = format!(
        r#"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
define void @k(ptr addrspace(2) %a, ptr addrspace(2) %b, ptr addrspace(1) %out, i32 %i) {{
entry:
  %alloca0 = alloca [2 x ptr addrspace(2)], align 8
  %v1 = getelementptr inbounds [2 x ptr addrspace(2)], ptr %alloca0, i64 0, i64 0
  %init = getelementptr inbounds float, ptr addrspace(2) %a, i64 6
  store ptr addrspace(2) %init, ptr %v1, align 8
  br label %walk
walk:
  %turn = phi i32 [ 0, %entry ], [ %next, %walk ]
  %acc = phi i32 [ 0, %entry ], [ %sum, %walk ]
  %p = load ptr addrspace(2), ptr %v1, align 8
  %val = load float, ptr addrspace(2) %p, align 4
  %bits = bitcast float %val to i32
  %sum = add i32 %acc, %bits
  %turn64 = zext i32 %turn to i64
  %wb = getelementptr inbounds float, ptr addrspace(2) %b, i64 %turn64
  store ptr addrspace(2) %wb, ptr %v1, align 8
  %next = add i32 %turn, 1
  %again = icmp ult i32 %next, 2
  br i1 %again, label %walk, label %exit
exit:
  store i32 %sum, ptr addrspace(1) %out, align 4
  ret void
}}
{KERNEL_META}"#
    );
    let tmp = std::path::Path::new("");
    let (spv, reflection) =
        crate::translate_sanitized_native_reflected(&ll, Stage::Kernel, tmp, Default::default())
            .expect("loop write-back local slot must translate via BDA retry");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val loop write-back");
    assert_metadata_and_translated_bda_agree(&ll, &reflection);
    let reachable = reachable_buffer_locations_from_final_load(&spv, &reflection, 2);
    assert!(
        reachable.contains(&0) && reachable.contains(&1),
        "both entry buffer 0 and loop write-back buffer 1 must be reachable; got {reachable:?}"
    );
}

#[test]
fn local_slot_single_dominating_store_stays_logical() {
    let ll = format!(
        r#"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
define void @k(ptr addrspace(2) %a, ptr addrspace(2) %b, ptr addrspace(1) %out, i32 %i) {{
entry:
  %alloca0 = alloca [2 x ptr addrspace(2)], align 8
  %v1 = getelementptr inbounds [2 x ptr addrspace(2)], ptr %alloca0, i64 0, i64 0
  %v2 = getelementptr inbounds [2 x ptr addrspace(2)], ptr %alloca0, i64 0, i64 1
  %pa = getelementptr inbounds float, ptr addrspace(2) %a, i64 6
  store ptr addrspace(2) %pa, ptr %v1, align 8
  %pb = getelementptr inbounds float, ptr addrspace(2) %b, i64 7
  store ptr addrspace(2) %pb, ptr %v2, align 8
  %cond = trunc i32 %i to i1
  br i1 %cond, label %left, label %right
left:
  %l = add i32 %i, 1
  br label %done
right:
  %r = add i32 %i, 2
  br label %done
done:
  %bias = phi i32 [ %l, %left ], [ %r, %right ]
  %p = load ptr addrspace(2), ptr %v2, align 8
  %val = load float, ptr addrspace(2) %p, align 4
  %bits = bitcast float %val to i32
  %res = add i32 %bits, %bias
  store i32 %res, ptr addrspace(1) %out, align 4
  ret void
}}
{KERNEL_META}"#
    );
    let tmp = std::path::Path::new("");
    let (spv, reflection) =
        crate::translate_sanitized_native_reflected(&ll, Stage::Kernel, tmp, Default::default())
            .expect("single dominating store must stay on primary logical path");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val single dominating store");
    assert!(
        !reflection
            .bindings
            .iter()
            .any(|b| b.kind == ResourceKind::BufferAddressTable),
        "single dominating store must not emit BufferAddressTable"
    );
    let metadata =
        crate::reflect_sanitized(&ll, Stage::Kernel, Default::default()).expect("reflect");
    assert!(
        !metadata
            .bindings
            .iter()
            .any(|b| b.kind == ResourceKind::BufferAddressTable),
        "metadata reflection must not emit BufferAddressTable for single dominating store"
    );
    assert!(
        !has_physical_storage_buffer_capability(&spv),
        "single dominating store must remain logical SPIR-V without PhysicalStorageBufferAddresses"
    );
    let reachable = reachable_buffer_locations_from_final_load(&spv, &reflection, 2);
    assert_eq!(
        reachable,
        HashSet::from_iter([1u32]),
        "single dominating store must reach only buffer 1 directly; got {reachable:?}"
    );
}

#[test]
fn readonly_helper_preserves_texture_zero() {
    let ll = include_str!("../../../tests/fixtures/case-readonly-tex.ll");
    let tmp = std::path::Path::new("");
    let (spv, _) =
        crate::translate_sanitized_native_reflected(ll, Stage::Kernel, tmp, Default::default())
            .expect("translate texture reload after peek");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val");
    let module = load_bytes(&spv).unwrap();
    // The images live in one descriptor heap, so the loaded image tells the textures apart: both calls and %y ask
    // %tex0, and %w1 asks %tex1.
    let images: Vec<Word> = module
        .all_inst_iter()
        .filter(|i| matches!(i.class.opcode, Op::ImageQuerySizeLod | Op::ImageQuerySize))
        .map(|i| match i.operands[0] {
            Operand::IdRef(image) => image,
            _ => panic!("expected an image"),
        })
        .collect();
    assert_eq!(images.len(), 4);
    assert!(images[0] == images[1] && images[1] == images[2] && images[2] != images[3], "{images:?}");
}

#[test]
fn readonly_helper_keeps_buffer_zero_logical() {
    let ll = include_str!("../../../tests/fixtures/case-readonly.ll");
    let tmp = std::path::Path::new("");
    let (spv, reflection) =
        crate::translate_sanitized_native_reflected(ll, Stage::Kernel, tmp, Default::default())
            .expect("translate buffer reload after peek");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val");
    assert!(!has_physical_storage_buffer_capability(&spv));
    assert_eq!(reachable_buffer_locations_from_final_load(&spv, &reflection, 1),
               HashSet::from_iter([0]));
}

#[test]
fn helper_checks_each_parameter_through_aliases_and_calls() {
    let ll = r#"
define void @k(ptr %a, ptr %b) {
entry:
  call void @outer(ptr %a, ptr %b)
  ret void
}
define internal void @outer(ptr %a, ptr %b) {
entry:
  %p = freeze ptr %a
  %c = icmp eq ptr %a, %b
  %q = select i1 %c, ptr %p, ptr %a
  call void @inner(ptr %b, ptr %q)
  ret void
}
define internal void @inner(ptr readonly %dst, ptr %src) {
entry:
  %v = load i32, ptr %src
  store i32 %v, ptr %dst
  ret void
}
"#;
    let parsed = crate::native::ir::LlModule::parse(ll).unwrap();
    let params = crate::native::tir::readonly_slot_params(&parsed.functions);
    assert_eq!(params["outer"], [true, false]);
    assert_eq!(params["inner"], [false, true]);

    for escape in [
        "store ptr %q, ptr %b",
        "%bits = ptrtoint ptr %q to i64",
        "call void @unknown(ptr %q)",
        "call void @outer(ptr %q, ptr %b)",
    ] {
        let changed = ll.replace("call void @inner(ptr %b, ptr %q)", escape);
        let parsed = crate::native::ir::LlModule::parse(&changed).unwrap();
        let params = crate::native::tir::readonly_slot_params(&parsed.functions);
        assert_ne!(params["outer"].first(), Some(&true), "{escape}");
    }
}

#[test]
fn holder_reloads_buffer_zero() {
    let ll = include_str!("../../../tests/fixtures/case-holder.ll");
    let tmp = std::path::Path::new("");
    let (spv, reflection) =
        crate::translate_sanitized_native_reflected(ll, Stage::Kernel, tmp, Default::default())
            .expect("translate a struct address reloaded from a stack slot");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val");
    assert_eq!(reachable_buffer_locations_from_final_load(&spv, &reflection, 1),
               HashSet::from_iter([0]));
}

#[test]
fn holder_requires_a_unique_stack_address() {
    let ll = include_str!("../../../tests/fixtures/case-holder.ll");
    let branched = ll.replace("  %p = load", r#"  %other = alloca { ptr addrspace(1) }, align 8
  %c = icmp eq ptr addrspace(1) %a, %out
  br i1 %c, label %change, label %join
change:
  store ptr %other, ptr %holder, align 8
  br label %join
join:
  %p = load"#);
    for (text, base) in [(ll, "%s"), (branched.as_str(), "%p")] {
        let parsed = crate::native::ir::LlModule::parse(text).unwrap();
        let gep = parsed.functions[0].carrier_insts().find_map(|i| i.gep().as_deref()).unwrap();
        assert_eq!(gep.base.value, crate::native::ir::LlValue::Local(base.into()));
    }
}

#[test]
fn local_slot_keeps_a_selected_buffer_argument() {
    let ll = include_str!("../../../tests/fixtures/pointer_table/select-args.ll");
    let tmp = std::path::Path::new("");
    let (spv, _) =
        crate::translate_sanitized_native_reflected(ll, Stage::Kernel, tmp, Default::default())
            .expect("a selected buffer argument has an address");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val");
    let module = load_bytes(&spv).unwrap();
    let wide: Vec<_> = module
        .types_global_values
        .iter()
        .filter(|i| i.class.opcode == Op::TypeInt && i.operands[0] == Operand::LiteralBit32(64))
        .map(|i| i.result_id)
        .collect();
    let picks = module
        .all_inst_iter()
        .filter(|i| i.class.opcode == Op::Select && wide.contains(&i.result_type))
        .count();
    assert!(picks >= 2, "both table entries choose between two addresses");
}

// The address of a pointer table goes into a struct and comes out again; the loads still have one reaching store each.
#[test]
fn table_address_through_a_struct_value() {
    let ll = r#"
target triple = "spirv-unknown-vulkan1.2"
%Ref = type { ptr, i64 }
%State = type { %Ref, %Ref }
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b) {
entry:
  %table = alloca [2 x ptr addrspace(1)], align 8
  %t0 = getelementptr inbounds [2 x ptr addrspace(1)], ptr %table, i64 0, i64 0
  store ptr addrspace(1) %a, ptr %t0, align 8
  %t1 = getelementptr inbounds [2 x ptr addrspace(1)], ptr %table, i64 0, i64 1
  store ptr addrspace(1) %b, ptr %t1, align 8
  %s0 = insertvalue %State undef, ptr %t0, 0, 0
  %s1 = insertvalue %State %s0, i64 2, 0, 1
  %s2 = insertvalue %State %s1, ptr null, 1, 0
  %ref = extractvalue %State %s2, 0
  %q = extractvalue %Ref %ref, 0
  %src = load ptr addrspace(1), ptr %q, align 8
  %q1 = getelementptr inbounds ptr addrspace(1), ptr %q, i64 1
  %dst = load ptr addrspace(1), ptr %q1, align 8
  %v = load i32, ptr addrspace(1) %src, align 4
  store i32 %v, ptr addrspace(1) %dst, align 4
  ret void
}
"#;
    let parsed = crate::native::ir::LlModule::parse(ll).unwrap();
    let function = &parsed.functions[0];
    let blocks: Vec<_> = function.blocks.iter().map(|b| b.typed.as_deref().unwrap()).collect();
    let reaching = crate::native::tir::analyze_tir_local_pointer_slots(
        &blocks, &function.params, Some(&parsed), &parsed.types,
        &Default::default(), &Default::default(), &Default::default(), false,
    );
    for (load, stored) in [("%src", "%a"), ("%dst", "%b")] {
        let Some(crate::slot_reaching::SlotLoadResult::Unique(value)) = reaching.load(load) else {
            panic!("{load}: {:?}", reaching.load(load));
        };
        assert_eq!(value.value, crate::native::ir::LlValue::Local(stored.into()));
    }
}

/// `gep i64, ptr %s, 1` names field 1 of a struct whose first field is a wrapped pointer; the analysis has no answer
/// for it, and the load must still read buffer %a and not become zero.
#[test]
fn one_index_step_over_a_wrapped_pointer_reads_the_stored_buffer() {
    let ll = include_str!("../../../tests/fixtures/local_slot_one_index_wrapped.ll");
    let m = load_bytes(&crate::translate_native_no_retry(ll, Stage::Kernel).expect("translate")).expect("load spv");
    let store = m.all_inst_iter().filter(|i| i.class.opcode == Op::Store).last().unwrap();
    let Operand::IdRef(stored) = &store.operands[1] else { panic!("store without a value") };
    let value = m.all_inst_iter().find(|i| i.result_id == Some(*stored)).unwrap();
    assert_eq!(value.class.opcode, Op::Load, "the stored value is read from the buffer");
}

/// Two pointers change places through their slots: %q0 is %b and %q1 is %a. The element index tells the buffers apart.
fn assert_swapped(ll: &str) {
    let m = load_bytes(&crate::translate_native_no_retry(ll, Stage::Kernel).expect("translate")).expect("load spv");
    let constants = const_u32_map(&m);
    let mut reads = Vec::new();
    for chain in m.all_inst_iter().filter(|i| i.class.opcode == Op::AccessChain) {
        let (Some(Operand::IdRef(root)), Some(Operand::IdRef(index))) = (chain.operands.first(), chain.operands.last())
        else {
            continue;
        };
        for decoration in &m.annotations {
            if let [Operand::IdRef(target), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(binding)] =
                decoration.operands.as_slice()
            {
                if target == root && matches!(constants.get(index), Some(9 | 10)) {
                    reads.push((*binding, constants[index]));
                }
            }
        }
    }
    reads.sort_unstable();
    assert_eq!(reads, [(0, 10), (1, 9)]);
}

#[test]
fn swapped_slots_read_the_other_buffer() {
    assert_swapped(include_str!("../../../tests/fixtures/local_slot_swap.ll"));
}

#[test]
fn slots_swapped_by_a_helper_read_the_other_buffer() {
    assert_swapped(include_str!("../../../tests/fixtures/local_slot_swap_in_helper.ll"));
}

fn assert_buffer_reads(spv: &[u8], expected: &[(u32, u32)]) {
    let module = load_bytes(spv).expect("load spv");
    let constants = const_u32_map(&module);
    let bindings = binding_map(&module);
    let defs = module.all_inst_iter()
        .filter_map(|inst| Some((inst.result_id?, inst)))
        .collect::<HashMap<_, _>>();
    let mut reads = Vec::new();
    for inst in entry_function(&module).blocks.iter().flat_map(|b| &b.instructions) {
        if inst.class.opcode != Op::Load {
            continue;
        }
        let Some(Operand::IdRef(ptr)) = inst.operands.first() else { continue };
        let (root, path) = resolve_var_root_and_path(*ptr, &defs, &constants);
        if let Some(&binding) = bindings.get(&root) {
            if binding < 2 {
                reads.push((binding, *path.expect("constant indices").last().expect("element")));
            }
        }
    }
    reads.sort_unstable();
    assert_eq!(reads, expected);
}

#[test]
fn local_slot_helper_reads_or_refuses_unresolved_phi() {
    let ll = include_str!("../../../tests/fixtures/local_slot_read_helper.ll");
    match crate::translate_native_no_retry(ll, Stage::Kernel) {
        Ok(spv) => assert_buffer_reads(&spv, &[(0, 4), (1, 9)]),
        Err(error) => assert!(error.contains("an unmodeled pointer placeholder"), "{error}"),
    }
}

#[test]
fn local_slot_placeholder_compared_with_null_translates() {
    let ll = include_str!("../../../tests/fixtures/local_slot_compare_null.ll");
    // The way of the driver: a pointer read from a slot may be null, so the test compares addresses.
    let translate = |ll: &str| crate::translate_native_no_retry(ll, Stage::Kernel);
    let spv = crate::chosen_pointer_bda_retry(ll, translate(ll), translate).expect("comparison does not dereference the pointer");
    crate::tools::spirv_val_bytes(&spv, std::path::Path::new("")).expect("validate");
}

fn copy_reaching(ll: &str) -> crate::native::tir::TirSlotReaching {
    let parsed = crate::native::ir::LlModule::parse(ll).unwrap();
    let function = &parsed.functions[0];
    let blocks: Vec<_> = function.blocks.iter().map(|b| b.typed.as_deref().unwrap()).collect();
    let params = crate::native::tir::readonly_slot_params(&parsed.functions);
    crate::native::tir::analyze_tir_local_pointer_slots(
        &blocks, &function.params, Some(&parsed), &parsed.types,
        &Default::default(), &Default::default(), &params, false,
    )
}

#[test]
fn memcpy_reloaded_destination() {
    use crate::slot_reaching::SlotLoadResult;
    let ll = include_str!("../../../tests/fixtures/local_slot_memcpy.ll")
        .replace("ptr align 8 %t", "ptr align 8 %dst")
        .replace("  call void", r#"  %holder = alloca ptr, align 8
  store ptr %t, ptr %holder, align 8
  %dst = load ptr, ptr %holder, align 8
  call void"#);
    let reaching = copy_reaching(&ll);
    let Some(SlotLoadResult::Unique(v)) = reaching.load("%q0") else { panic!("lost destination") };
    assert_eq!(v.value, crate::native::ir::LlValue::Local("%a".into()));

    let branched = ll.replace("  %dst = load", r#"  %other = alloca %Pair, align 8
  %c = icmp eq i32 %i, 0
  br i1 %c, label %change, label %join
change:
  store ptr %other, ptr %holder, align 8
  br label %join
join:
  %dst = load"#);
    assert_eq!(copy_reaching(&branched).load("%q0"), Some(&SlotLoadResult::Ambiguous));
}

#[test]
fn memcpy_overwrites_same_block_store() {
    use crate::slot_reaching::SlotLoadResult;
    let ll = include_str!("../../../tests/fixtures/local_slot_memcpy.ll")
        .replace("{ ptr addrspace(1), ptr addrspace(1) }", "[2 x ptr addrspace(1)]")
        .replace("  call void", r#"  %old = getelementptr %Pair, ptr %t, i64 0, i32 0
  store ptr addrspace(1) %b, ptr %old, align 8
  %before = load ptr addrspace(1), ptr %old, align 8
  call void"#);
    let reaching = copy_reaching(&ll);
    let Some(SlotLoadResult::Unique(old)) = reaching.load("%before") else { panic!("lost store") };
    assert_eq!(old.value, crate::native::ir::LlValue::Local("%b".into()));
    let Some(SlotLoadResult::Unique(v)) = reaching.load("%q0") else { panic!("lost copy") };
    assert_eq!(v.value, crate::native::ir::LlValue::Local("%a".into()));

    let unwritten = ll.replace("  store ptr addrspace(1) %a, ptr %sf0, align 8\n", "");
    assert_eq!(copy_reaching(&unwritten).load("%q0"), Some(&SlotLoadResult::Ambiguous));
}

fn assert_copy_helper_writes_dst(body: &str) {
    let ll = format!(r#"
%Pair = type {{ ptr addrspace(1), ptr addrspace(1) }}
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)
define void @k(ptr addrspace(1) %a) {{
entry:
  %t = alloca %Pair, align 8
  %s = alloca %Pair, align 8
  store ptr addrspace(1) %a, ptr %t, align 8
  call void @copy(ptr %t, ptr %s)
  %q = load ptr addrspace(1), ptr %t, align 8
  ret void
}}
define internal void @copy(ptr readonly %dst, ptr %src) {{
entry:
  {body}
  ret void
}}
"#);
    let parsed = crate::native::ir::LlModule::parse(&ll).unwrap();
    let params = crate::native::tir::readonly_slot_params(&parsed.functions);
    assert_eq!(params["copy"], [false, true]);
    assert_eq!(copy_reaching(&ll).load("%q"), Some(&crate::slot_reaching::SlotLoadResult::Ambiguous));
}

#[test]
fn memcpy_helper_writes_readonly_dst() {
    assert_copy_helper_writes_dst("call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 16, i1 false)");
}

#[test]
fn local_slot_memcpy_keeps_original_pointers() {
    let ll = include_str!("../../../tests/fixtures/local_slot_memcpy.ll");
    let spv = crate::translate_native_no_retry(ll, Stage::Kernel).expect("copy pointer fields");
    assert_buffer_reads(&spv, &[(0, 13), (1, 2)]);
}

#[test]
fn local_slot_memcpy_only_forwards_complete_slots() {
    use crate::slot_reaching::SlotLoadResult;
    let ll = include_str!("../../../tests/fixtures/local_slot_memcpy.ll")
        .replace("i64 16, i1 false", "i64 12, i1 false");
    let parsed = crate::native::ir::LlModule::parse(&ll).unwrap();
    let function = &parsed.functions[0];
    let blocks: Vec<_> = function.blocks.iter().map(|b| b.typed.as_deref().unwrap()).collect();
    let reaching = crate::native::tir::analyze_tir_local_pointer_slots(
        &blocks, &function.params, Some(&parsed), &parsed.types,
        &Default::default(), &Default::default(), &Default::default(), false,
    );
    let Some(SlotLoadResult::Unique(value)) = reaching.load("%q0") else {
        panic!("first slot fully covered");
    };
    assert_eq!(value.value, crate::native::ir::LlValue::Local("%a".into()));
    assert_eq!(reaching.load("%q1"), Some(&SlotLoadResult::Ambiguous));
}

#[test]
fn struct_store_helper_writes_readonly_dst() {
    assert_copy_helper_writes_dst("%w = load %Pair, ptr %src, align 8\n  store %Pair %w, ptr %dst, align 8");
}

#[test]
fn local_slot_struct_copy_keeps_original_pointers() {
    let ll = include_str!("../../../tests/fixtures/local_slot_struct_copy.ll");
    let spv = crate::translate_native_no_retry(ll, Stage::Kernel).expect("copy pointer fields");
    assert_buffer_reads(&spv, &[(0, 16), (1, 5)]);
}

#[test]
fn local_slot_struct_copy_takes_snapshot_at_load() {
    let ll = include_str!("../../../tests/fixtures/local_slot_struct_copy.ll");
    let store = "  store %Pair %w, ptr %t, align 8\n";
    let ll = ll.replace(store, "").replace("  %rf0 =", &format!("{store}  %rf0 ="));
    let spv = crate::translate_native_no_retry(&ll, Stage::Kernel).expect("store earlier snapshot");
    assert_buffer_reads(&spv, &[(0, 16), (1, 5)]);
}

#[test]
fn local_slot_stored_on_some_paths_is_read_again_after_its_value_changes() {
    let ll = include_str!("../../../tests/fixtures/local_slot_loop_carried.ll");
    // The id of the stored value names this iteration's address, not the one the slot holds, so the load stays a
    // placeholder here. The retry with helpers inlined reads the address out of the slot.
    let error = crate::translate_native_no_retry(ll, Stage::Kernel).expect_err("the load must not be replaced");
    assert!(error.contains("pointer placeholder"), "{error}");
    let inlined = crate::inline_and_forward_object_fields(ll).expect("inline the helper");
    let tmp = std::path::Path::new("");
    let (spv, _) =
        crate::translate_sanitized_native_reflected(&inlined, Stage::Kernel, tmp, Default::default())
            .expect("translate the inlined text");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val");
    assert!(has_physical_storage_buffer_capability(&spv));
}

#[test]
fn local_slot_texture_selected_again_is_not_forwarded() {
    let ll = include_str!("../../../tests/fixtures/local_slot_loop_carried_texture.ll");
    assert!(crate::translate_native_no_retry(ll, Stage::Kernel).is_err());
}

#[test]
fn local_slot_pointer_step_counts_bytes_between_unequal_members() {
    let ll = include_str!("../../../tests/fixtures/local_slot_member_step.ll");
    let spv = crate::translate_native_no_retry(ll, Stage::Kernel).expect("translate");
    assert_buffer_reads(&spv, &[(0, 4)]);
}

#[test]
fn pointer_phi_with_a_wrongly_guessed_root_is_refused_and_lowered_again() {
    let ll = include_str!("../../../tests/fixtures/local_slot_forward_phi_root.ll");
    let error = crate::translate_native_no_retry(ll, Stage::Kernel).expect_err("the guess must not stand");
    assert!(error.contains("has another root"), "{error}");
    let tmp = std::path::Path::new("");
    let (spv, _) =
        crate::translate_sanitized_native_reflected(ll, Stage::Kernel, tmp, Default::default())
            .expect("lower the merges by object number");
    tools::spirv_val_bytes(&spv, tmp).expect("spirv-val");
}

#[test]
fn two_pointers_that_change_places_in_a_loop_are_not_given_one_buffer() {
    // one buffer was assumed for both and the step was lost: the loop read the wrong bytes
    for ll in [
        include_str!("../../../tests/fixtures/block-memory/sl13.ll"),
        include_str!("../../../tests/fixtures/block-memory/sw01.ll"),
    ] {
        let error = crate::native::emit_vulkan_spirv(ll).unwrap_err();
        assert!(error.contains("has another root than an earlier pointer phi assumed"), "{error}");
        crate::reset_retry_thread_state();
        crate::translate_native_no_retry_constructed_with_options(ll, crate::passes::Stage::Kernel, Default::default()).unwrap();
    }
}

#[test]
fn a_scalar_walk_over_a_vector_array_carries_into_the_next_vector() {
    // `[4 x <4 x float>], 0, 0, i` was kept as lane i of vector 0: every i above 3 read nothing
    for (ll, walks) in [
        (include_str!("../../../tests/fixtures/block-memory/tv04.ll"), 3),
        (include_str!("../../../tests/fixtures/block-memory/tv05.ll"), 4),
        (include_str!("../../../tests/fixtures/block-memory/tv16.ll"), 2),
    ] {
        crate::reset_retry_thread_state();
        let spv = crate::translate_native_no_retry_constructed_with_options(ll, Stage::Kernel, Default::default()).unwrap();
        let words: Vec<u32> = spv.chunks_exact(4).map(|w| u32::from_le_bytes(w.try_into().unwrap())).collect();
        let (mut at, mut lanes) = (5, 0);
        while at < words.len() {
            lanes += usize::from(words[at] & 0xffff == 199); // OpBitwiseAnd
            at += (words[at] >> 16) as usize;
        }
        assert!(lanes >= walks, "{lanes} of {walks} lane indices are kept inside their vector");
    }
}

/// `select(c, a, table[1])` is stepped in both arms of a branch. Its address was built in the first arm, and the
/// other one read it from a variable nothing had written.
#[test]
fn an_address_chosen_before_a_branch_does_not_go_through_a_variable() {
    let ll = include_str!("../../../tests/fixtures/selected_address_two_arms.ll");
    let spv = crate::translate_sanitized_native(ll, Stage::Kernel, &std::env::temp_dir()).expect("translate");
    let m = load_bytes(&spv).expect("load spv");
    let wide: HashSet<Word> = m
        .types_global_values
        .iter()
        .filter(|i| i.class.opcode == Op::TypeInt && i.operands.first() == Some(&Operand::LiteralBit32(64)))
        .filter_map(|i| i.result_id)
        .collect();
    let pointers: HashSet<Word> = m
        .types_global_values
        .iter()
        .filter(|i| i.class.opcode == Op::TypePointer)
        .filter(|i| matches!(i.operands.get(1), Some(Operand::IdRef(ty)) if wide.contains(ty)))
        .filter_map(|i| i.result_id)
        .collect();
    let spilled = m
        .all_inst_iter()
        .filter(|i| i.class.opcode == Op::Variable && i.result_type.is_some_and(|ty| pointers.contains(&ty)))
        .count();
    assert_eq!(spilled, 0, "the address is built where the pointer is chosen");
}

/// `p[n]` from the first element of a two-dimensional table can land in the second row, so no single row's stores
/// answer it.
#[test]
fn a_step_of_unknown_length_over_rows_has_no_unique_store() {
    let ll = r#"
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i64 %n) {
entry:
  %h = alloca [2 x [2 x ptr addrspace(1)]], align 8
  %s0 = getelementptr inbounds [2 x [2 x ptr addrspace(1)]], ptr %h, i64 0, i64 0, i64 0
  store ptr addrspace(1) %a, ptr %s0, align 8
  %s2 = getelementptr inbounds [2 x [2 x ptr addrspace(1)]], ptr %h, i64 0, i64 1, i64 0
  store ptr addrspace(1) %b, ptr %s2, align 8
  %q = getelementptr inbounds ptr addrspace(1), ptr %s0, i64 %n
  %p = load ptr addrspace(1), ptr %q, align 8
  %v = load i32, ptr addrspace(1) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}
"#;
    assert!(copy_reaching(ll).is_ambiguous_non_deferred("%p"));
}

/// `p2 = phi [a], [p2]` is `a`: left in place, the phi that takes `p2` kept only the buffer it started with.
#[test]
fn a_phi_of_itself_is_the_other_value() {
    let ll = r#"
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %n) {
entry:
  br label %loop
loop:
  %j = phi i32 [ 0, %entry ], [ %jn, %loop ]
  %p1 = phi ptr addrspace(1) [ %b, %entry ], [ %p2, %loop ]
  %p2 = phi ptr addrspace(1) [ %a, %entry ], [ %p2, %loop ]
  %v = load i32, ptr addrspace(1) %p1, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  %jn = add i32 %j, 1
  %e = icmp eq i32 %jn, %n
  br i1 %e, label %exit, label %loop
exit:
  ret void
}
"#;
    let parsed = crate::native::ir::LlModule::parse(ll).unwrap();
    let phis: Vec<_> = parsed.functions[0]
        .blocks
        .iter()
        .flat_map(|b| &b.typed.as_deref().unwrap().insts)
        .filter_map(|i| Some((i.result.clone()?, format!("{:?}", i.phi_incoming().as_ref()?.1))))
        .collect();
    assert!(!phis.iter().any(|(name, _)| name == "%p2"), "{phis:?}");
    let (_, p1) = phis.iter().find(|(name, _)| name == "%p1").expect("%p1");
    assert!(p1.contains("%a") && !p1.contains("%p2"), "{p1}");
}

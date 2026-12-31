use super::*;

fn kernel(ll: &str) -> Module {
    // No pipeline states the size of the group here, and the default is 64.
    let ll = &["1", "47"].iter().fold(ll.to_string(), |ll, n| {
        ll.replace(&format!("!\"air.max_work_group_size\", i32 {n}}}"), "!\"air.max_work_group_size\", i32 64}")
    });
    let bytes = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, whole_workgroup_options(),
    ).expect("translate AIR");
    crate::tools::spirv_val_bytes(&bytes, std::path::Path::new("")).expect("validate kernel");
    load_bytes(&bytes).unwrap()
}

#[test]
fn aggregate_memory_types() {
    for ll in [
        include_str!("../../../../webgpu/zero2.ll"),
        include_str!("../../../../webgpu/zero9.ll"),
        include_str!("../../../../webgpu/wl10.ll"),
    ] {
        let m = kernel(ll);
        assert!(m.all_inst_iter().any(|i| i.class.opcode == Op::Store));
        if ll.contains("llvm.memset") {
            assert!(m.all_inst_iter().any(|i| i.class.opcode == Op::CopyLogical));
        }
    }
}

#[test]
fn nested_device_fill() {
    let ll = include_str!("../../../../webgpu/ptr0.ll");
    let m = kernel(ll);
    // Two explicit vectors, a record and a vector for the crossing fill,
    // one whole outer element and the last explicit vector.
    assert!(m.all_inst_iter().filter(|i| i.class.opcode == Op::Store).count() >= 6);
    assert!(!m.all_inst_iter().any(|i| i.class.opcode == Op::LoopMerge));
    let filled = kernel(&ll.replace("i8 0, i64 48", "i8 -91, i64 47"));
    assert!(filled.types_global_values.iter().any(|i| i.class.opcode == Op::Constant
        && i.operands == [Operand::LiteralBit32(0xa5a5a5a5)]));
}

#[test]
fn large_device_fill_is_bounded() {
    let ll = include_str!("../../../../webgpu/ptr0.ll");
    let start = ll.find("  %0 = load").unwrap();
    let end = ll.find("  ret void").unwrap();
    let mut ll = ll.replace("i32 192", "i32 4097");
    ll.replace_range(start..end,
        "  call void @llvm.memset.p1.i64(ptr addrspace(1) align 1 %output, i8 37, i64 4097, i1 false)\n");
    let m = kernel(&ll);
    assert!(m.all_inst_iter().any(|i| i.class.opcode == Op::LoopMerge));
}

#[test]
fn threadgroup_word_aliases() {
    for ll in [
        include_str!("../../../../webgpu/alias0.ll"),
        include_str!("../../../../webgpu/alias1.ll"),
        include_str!("../../../../webgpu/alias2.ll"),
        include_str!("../../../../webgpu/alias3.ll"),
        include_str!("../../../../webgpu/alias4.ll"),
    ] {
        let m = kernel(ll);
        let wg: HashSet<_> = m.types_global_values.iter().filter_map(|i| {
            (i.class.opcode == Op::TypePointer
                && i.operands.first() == Some(&Operand::StorageClass(StorageClass::Workgroup)))
                .then_some(i.result_id?)
        }).collect();
        let ptrs: HashSet<_> = m.all_inst_iter().filter_map(|i| {
            wg.contains(&i.result_type?).then_some(i.result_id?)
        }).collect();
        let ops: Vec<_> = m.all_inst_iter().filter_map(|i| {
            let Operand::IdRef(p) = i.operands.first()? else { return None };
            ptrs.contains(p).then_some(i.class.opcode)
        }).collect();
        assert!(ops.contains(&Op::Load) && ops.contains(&Op::Store));
        assert!(m.all_inst_iter().any(|i| i.class.opcode == Op::Bitcast));
    }
}

#[test]
fn threadgroup_store_precedes_aliased_float_load() {
    let ll = r#"
@words = internal addrspace(3) global [64 x i32] undef, align 16
define void @k(i32 %i) {
entry:
  %p = getelementptr [16 x { i32, float, half, half }], ptr addrspace(3) @words, i32 0, i32 %i
  store { i32, float, half, half } zeroinitializer, ptr addrspace(3) %p, align 4
  %f = load float, ptr addrspace(3) %p, align 4
  store float %f, ptr addrspace(3) @words, align 4
  ret void
}
"#;
    let bytes = super::super::emit_vulkan_spirv(ll).unwrap();
    assert_no_pointer_bitcasts(&bytes);
    let m = load_bytes(&bytes).unwrap();
    let ops: Vec<_> = m.all_inst_iter().map(|i| i.class.opcode).collect();
    let store = ops.iter().position(|op| *op == Op::Store).unwrap();
    let load = ops.iter().rposition(|op| *op == Op::Load).unwrap();
    assert!(store < load && ops[load..].contains(&Op::Bitcast));
}

#[test]
fn rows_of_other_elements_than_the_declared_ones() {
    // `(*(device array<uint, 1> *)bytes)[i]`: the step is one uint, not one record of the declared type.
    let tmp = std::env::temp_dir().join(format!("metal2vulkan_rows_{}", std::process::id()));
    let _ = std::fs::create_dir_all(&tmp);
    for (name, ll) in [
        ("m1", include_str!("../../../../webgpu/m1.ll")),
        ("v1", include_str!("../../../../webgpu/v1.ll")),
        ("v3", include_str!("../../../../webgpu/v3.ll")),
        ("v6", include_str!("../../../../webgpu/v6.ll")),
        ("w5", include_str!("../../../../webgpu/w5.ll")),
    ] {
        let bytes = crate::translate_sanitized_native(ll, crate::passes::Stage::Kernel, &tmp)
            .unwrap_or_else(|e| panic!("{name}: {e}"));
        crate::tools::spirv_val_bytes(&bytes, &tmp).unwrap_or_else(|e| panic!("{name}: {e}"));
        // Addressed by word: no runtime array of the declared records is left.
        let m = load_bytes(&bytes).unwrap();
        let word = |id: Word| m.types_global_values.iter().any(|i| i.result_id == Some(id) && i.class.opcode == Op::TypeInt);
        assert!(m.types_global_values.iter().filter(|i| i.class.opcode == Op::TypeRuntimeArray)
            .all(|i| matches!(i.operands.first(), Some(Operand::IdRef(id)) if word(*id))), "{name}");
    }
    let _ = std::fs::remove_dir_all(&tmp);
}

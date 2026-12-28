use super::*;
use crate::native::cfg::id_ref_operand;
use crate::passes::Stage;
use crate::spirv_module::Instruction;
use spirv::Op::*;

fn input(inst: &Instruction, index: usize) -> Word {
    id_ref_operand(&inst.operands[index]).unwrap()
}

fn def(module: &Module, id: Word) -> &Instruction {
    module.all_inst_iter().find(|i| i.result_id == Some(id)).unwrap()
}

fn check(ll: &str, expected: &[Op]) -> Module {
    let (ll, _) = crate::tools::sanitize_ll_text_with_datalayout(ll);
    let spv = crate::translate_sanitized_native(&ll, Stage::Kernel, std::path::Path::new(""))
        .expect("translate cast atomics");
    assert_no_pointer_bitcasts(&spv);
    let module = load_bytes(spv).unwrap();
    let mut ops = Vec::new();
    for inst in module.all_inst_iter() {
        let op = inst.class.opcode;
        if !matches!(op, AtomicLoad | AtomicStore)
            && !crate::emitted_effects::is_atomic_read_modify_write(op)
        {
            continue;
        }
        ops.push(op);
        let ptr = def(&module, input(inst, 0));
        let ty = def(&module, ptr.result_type.unwrap());
        assert_eq!(ty.class.opcode, TypePointer);
        assert_eq!(ty.operands[0], Operand::StorageClass(StorageClass::StorageBuffer));
        let word = def(&module, input(ty, 1));
        assert_eq!(word.class.opcode, TypeInt);
        assert_eq!(word.operands[0], Operand::LiteralBit32(32));
        if op != AtomicStore {
            assert_eq!(inst.result_type, word.result_id);
        }
    }
    assert_eq!(ops, expected);
    module
}

#[test]
fn at01_atomic_only_uchar_declaration_uses_words() {
    check(include_str!("../../../tests/fixtures/block-memory/at01.ll"), &[
        AtomicStore, AtomicIAdd, AtomicISub, AtomicAnd, AtomicOr, AtomicXor, AtomicLoad,
    ]);
}

#[test]
fn at05_byte_reads_share_atomic_storage() {
    let module = check(include_str!("../../../tests/fixtures/block-memory/at05.ll"), &[AtomicStore]);
    let store = module.all_inst_iter().find(|i| i.class.opcode == AtomicStore).unwrap();
    let base = input(def(&module, input(store, 0)), 0);
    assert!(module.all_inst_iter().any(|i| {
        if i.class.opcode != Load {
            return false;
        }
        let ptr = def(&module, input(i, 0));
        matches!(ptr.class.opcode, AccessChain | InBoundsAccessChain) && input(ptr, 0) == base
    }));
}

#[test]
fn at06_byte_writes_update_atomic_lanes() {
    check(include_str!("../../../tests/fixtures/block-memory/at06.ll"), &[
        AtomicAnd, AtomicOr, AtomicAnd, AtomicOr, AtomicAnd, AtomicOr, AtomicAnd, AtomicOr,
        AtomicLoad,
    ]);
}

#[test]
fn subword_storage_is_local_to_cast_atomic_targets() {
    let ll = include_str!("../../../tests/fixtures/block-memory/at01.ll").replace("uchar", "ushort");
    let ir = crate::native::ir::LlModule::parse(&ll).unwrap();
    let target = ("q01".to_string(), "%s".to_string());
    assert!(ir.raw_buffer_params.contains(&target));
    assert!(!ir.byte_storage_roots.contains(&target));
    assert!(!ir.raw_buffer_params.contains(&("q01".into(), "%a".into())));
    let typed = crate::native::ir::LlModule::parse(&ll.replace("ushort", "uint")).unwrap();
    assert!(!typed.raw_buffer_params.contains(&target));
}

fn word_index<'a>(module: &'a Module, atomic: &Instruction) -> &'a Instruction {
    let ptr = def(module, input(atomic, 0));
    assert!(matches!(ptr.class.opcode, AccessChain | InBoundsAccessChain));
    def(module, input(ptr, ptr.operands.len() - 1))
}

#[test]
fn known_misalignment_is_refused_before_word_division() {
    let ll = include_str!("../../../tests/fixtures/block-memory/at02.ll")
        .replace("%s, i64 4", "%s, i64 2");
    let err = crate::native::emit_vulkan_spirv(&ll).unwrap_err();
    assert!(err.contains("atomic offset is not 4-byte aligned"), "{err}");
}

#[test]
fn dynamic_byte_offset_is_divided_by_four() {
    let ll = include_str!("../../../tests/fixtures/block-memory/at01.ll").replace(
        "bitcast ptr addrspace(1) %s to ptr addrspace(1)",
        "getelementptr i8, ptr addrspace(1) %s, i32 %0",
    );
    let module = load_bytes(crate::native::emit_vulkan_spirv(&ll).unwrap()).unwrap();
    let add = module.all_inst_iter().find(|i| i.class.opcode == AtomicIAdd).unwrap();
    let div = word_index(&module, add);
    assert_eq!(div.class.opcode, UDiv);
    assert_eq!(def(&module, input(div, 1)).operands, [Operand::LiteralBit32(4)]);
}

#[test]
fn at02_signed_and_unsigned_extrema_use_distinct_words() {
    let module = check(include_str!("../../../tests/fixtures/block-memory/at02.ll"), &[
        AtomicStore, AtomicUMin, AtomicUMax, AtomicLoad,
        AtomicStore, AtomicSMin, AtomicSMax, AtomicLoad,
    ]);
    for (op, index, value) in [
        (AtomicUMin, 0, 80), (AtomicUMax, 0, 65),
        (AtomicSMin, 1, -12), (AtomicSMax, 1, -18),
    ] {
        let rmw = module.all_inst_iter().find(|i| i.class.opcode == op).unwrap();
        assert_eq!(word_index(&module, rmw).operands, [Operand::LiteralBit32(index)]);
        assert_eq!(def(&module, input(rmw, 3)).operands, [Operand::LiteralBit32(value as u32)]);
    }
}

// Reduced AIR for the exchange kernels, whose compiler output is not in the fixtures.
const EXCHANGES: &str = r#"
define void @swap(ptr addrspace(1) %s, ptr addrspace(1) %out) {
entry:
  %expected = alloca i32, align 4
  store i32 999, ptr %expected, align 4
  %q = bitcast ptr addrspace(1) %s to ptr addrspace(1)
  call void @air.atomic.global.store.i32(ptr addrspace(1) %q, i32 10, i32 0, i32 2, i1 true)
  %old = call i32 @air.atomic.global.xchg.i32(ptr addrspace(1) %q, i32 50, i32 0, i32 2, i1 true)
  store i32 %old, ptr addrspace(1) %out, align 4
  %seen = call i32 @air.atomic.global.cmpxchg.weak.i32(ptr addrspace(1) %q, ptr %expected, i32 123, i32 0, i32 0, i32 2, i1 true)
  %after = load i32, ptr %expected, align 4
  %next = getelementptr i32, ptr addrspace(1) %out, i64 1
  store i32 %after, ptr addrspace(1) %next, align 4
  ret void
}
declare void @air.atomic.global.store.i32(ptr addrspace(1), i32, i32, i32, i1)
declare i32 @air.atomic.global.xchg.i32(ptr addrspace(1), i32, i32, i32, i1)
declare i32 @air.atomic.global.cmpxchg.weak.i32(ptr addrspace(1), ptr, i32, i32, i32, i32, i1)
!air.kernel = !{!0}
!0 = !{ptr @swap, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
"#;

#[test]
fn at03_exchange_returns_previous_word() {
    let module = check(EXCHANGES, &[AtomicStore, AtomicExchange, AtomicCompareExchange]);
    let old = module.all_inst_iter().find(|i| i.class.opcode == AtomicExchange).unwrap();
    assert!(module.all_inst_iter().any(|i| {
        i.class.opcode == Store && Some(input(i, 1)) == old.result_id
    }));
}

#[test]
fn at04_compare_exchange_writes_observed_word_to_expected() {
    check(EXCHANGES, &[AtomicStore, AtomicExchange, AtomicCompareExchange]);
    // Inspect the expected slot before local variable promotion.
    let module = load_bytes(crate::native::emit_vulkan_spirv(EXCHANGES).unwrap()).unwrap();
    let cas = module.all_inst_iter().find(|i| i.class.opcode == AtomicCompareExchange).unwrap();
    assert_eq!(def(&module, input(cas, 4)).operands, [Operand::LiteralBit32(123)]);
    let expected = def(&module, input(cas, 5));
    assert_eq!(expected.class.opcode, Load);
    assert!(module.all_inst_iter().any(|i| {
        i.class.opcode == Store && input(i, 0) == input(expected, 0)
            && Some(input(i, 1)) == cas.result_id
    }));
}

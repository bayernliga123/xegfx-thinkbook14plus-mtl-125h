use super::super::{cfg::id_ref_operand, emit_vulkan_spirv};
use super::*;
use crate::passes::Stage;
use crate::spirv_module::Instruction;
use spirv::GlslStd450Op;

fn emit(ll: &str) -> Module {
    let module = load_bytes(emit_vulkan_spirv(ll).unwrap()).unwrap();
    for i in module.all_inst_iter() {
        if i.class.opcode == Op::TypeInt {
            assert!(matches!(i.operands[0], Operand::LiteralBit32(8 | 16 | 32 | 64)));
        }
        if matches!(i.class.opcode, Op::UConvert | Op::SConvert) {
            assert_ne!(i.result_type, def(&module, &i.operands[0]).result_type);
        }
    }
    module
}

fn def<'a>(m: &'a Module, operand: &Operand) -> &'a Instruction {
    let id = id_ref_operand(operand).unwrap();
    m.all_inst_iter().find(|i| i.result_id == Some(id)).unwrap()
}

fn literal(m: &Module, operand: &Operand) -> u32 {
    let i = def(m, operand);
    if i.class.opcode == Op::IAdd {
        return literal(m, &i.operands[0]).checked_add(literal(m, &i.operands[1])).unwrap();
    }
    assert_eq!(i.class.opcode, Op::Constant);
    match i.operands[0] {
        Operand::LiteralBit32(n) => n,
        Operand::LiteralBit64(n) => u32::try_from(n).unwrap(),
        _ => panic!("expected integer constant"),
    }
}

fn byte_indices(m: &Module, op: Op) -> Vec<u32> {
    byte_indices_with_cursor(m, op, None)
}

fn byte_indices_with_cursor(m: &Module, op: Op, cursor: Option<Word>) -> Vec<u32> {
    m.all_inst_iter().filter(|i| i.class.opcode == op).map(|i| {
        let ptr = def(m, &i.operands[0]);
        assert_eq!(ptr.class.opcode, Op::InBoundsAccessChain);
        let value = if op == Op::Load { i } else { def(m, &i.operands[1]) };
        let ty = def(m, &Operand::IdRef(value.result_type.unwrap()));
        assert_eq!(ty.class.opcode, Op::TypeInt);
        assert_eq!(ty.operands[0], Operand::LiteralBit32(8));
        let index = ptr.operands.last().unwrap();
        if let Some(cursor) = cursor {
            let add = def(m, index);
            assert_eq!(add.class.opcode, Op::IAdd);
            assert_eq!(id_ref_operand(&add.operands[1]), Some(cursor));
            literal(m, &add.operands[0])
        } else {
            literal(m, index)
        }
    }).collect()
}

// The original emitter either refused these accesses or transferred the entire carrier.
fn check_accesses(space: u32, bits: u32) {
    let (params, local, ptr) = if space == 0 {
        (String::new(), "%p = alloca [16 x i8], align 8", "ptr".to_string())
    } else {
        let ptr = format!("ptr addrspace({space})");
        (format!("{ptr} %p"), "", ptr)
    };
    for (start, align) in [(0, 8), (3, 1)] {
        // Space 2 stores exercise only the emitter. Real Metal constant buffers are read-only.
        let store = format!("store i{bits} %v, {ptr} %q, align {align}");
        let m = emit(&format!(r#"
define i64 @k({params}) {{
entry:
  {local}
  %q = getelementptr i8, {ptr} %p, i32 {start}
  %v = load i{bits}, {ptr} %q, align {align}
  {store}
  %out = zext i{bits} %v to i64
  ret i64 %out
}}
"#));
        let cursor = (space == 3).then(|| {
            assert_eq!(m.functions[0].parameters.len(), 2);
            let param = &m.functions[0].parameters[1];
            assert_eq!(param.class.opcode, Op::FunctionParameter);
            let ty = def(&m, &Operand::IdRef(param.result_type.unwrap()));
            assert_eq!(ty.class.opcode, Op::TypeInt);
            assert_eq!(ty.operands, [Operand::LiteralBit32(32), Operand::LiteralBit32(0)]);
            param.result_id.unwrap()
        });
        let expected = (start..start + bits / 8).collect::<Vec<_>>();
        assert_eq!(byte_indices_with_cursor(&m, Op::Load, cursor), expected);
        assert_eq!(byte_indices_with_cursor(&m, Op::Store, cursor), expected);
        let shifts = m.all_inst_iter().filter(|i| i.class.opcode == Op::ShiftLeftLogical)
            .map(|i| literal(&m, &i.operands[1])).collect::<Vec<_>>();
        assert_eq!(shifts, (8..bits).step_by(8).collect::<Vec<_>>());
    }
}

#[test]
fn i24_device() {
    check_accesses(1, 24);
}

#[test]
fn i24_constant() {
    check_accesses(2, 24);
}

#[test]
fn i24_threadgroup() {
    check_accesses(3, 24);
    let m = emit(r#"
@tile = internal addrspace(3) global [2 x i24] undef, align 4
define void @k() {
entry:
  %p = getelementptr [2 x i24], ptr addrspace(3) @tile, i32 0, i32 1
  store i24 -1, ptr addrspace(3) %p, align 4
  ret void
}
"#);
    assert_eq!(byte_indices(&m, Op::Store), [4, 5, 6]);
}

#[test]
fn i24_stack() {
    let m = emit(r#"
define i32 @k(i32 %x) {
entry:
  %p = alloca i24, align 4
  %n = trunc i32 %x to i24
  store i24 %n, ptr %p, align 4
  %v = load i24, ptr %p, align 4
  %z = zext i24 %v to i32
  ret i32 %z
}
"#);
    assert_eq!(byte_indices(&m, Op::Store), [0, 1, 2]);
    assert_eq!(byte_indices(&m, Op::Load), [0, 1, 2]);
    check_accesses(0, 24);
}

#[test]
fn i48_and_other_wide_accesses() {
    for bits in [48, 40, 56] {
        for space in 0..=3 {
            check_accesses(space, bits);
        }
    }
}

#[test]
fn i24_store_stops_before_next_byte() {
    let m = emit(r#"
define void @k(ptr addrspace(1) %p) {
entry:
  %q = getelementptr i8, ptr addrspace(1) %p, i32 3
  store i24 1193046, ptr addrspace(1) %q, align 1
  ret void
}
"#);
    assert_eq!(byte_indices(&m, Op::Store), [3, 4, 5]);
    assert!(!m.all_inst_iter().any(|i| matches!(i.class.opcode, Op::AtomicAnd | Op::AtomicOr)));
    for (lane, store) in m.all_inst_iter().filter(|i| i.class.opcode == Op::Store).enumerate() {
        let byte = def(&m, &store.operands[1]);
        assert_eq!(byte.class.opcode, Op::UConvert);
        let mut value = &byte.operands[0];
        if lane > 0 {
            let shift = def(&m, value);
            assert_eq!(shift.class.opcode, Op::ShiftRightLogical);
            assert_eq!(literal(&m, &shift.operands[1]), 8 * lane as u32);
            value = &shift.operands[0];
        }
        assert_eq!(literal(&m, value), 0x123456);
    }
}

#[test]
fn sext_after_i24_ashr() {
    // The first ashr used to read bit 31 even though trunc cleared that bit.
    let m = emit(r#"
define i32 @k(i32 %x) {
entry:
  %n = trunc i32 %x to i24
  %a = ashr i24 %n, 2
  %s = sext i24 %a to i32
  ret i32 %s
}
"#);
    let mut value = m.all_inst_iter().find(|i| i.class.opcode == Op::ReturnValue).unwrap();
    for (op, n) in [
        (Op::CopyObject, 0),
        (Op::ShiftRightArithmetic, 8),
        (Op::ShiftLeftLogical, 8),
        (Op::BitwiseAnd, 0xffffff),
        (Op::ShiftRightArithmetic, 2),
        (Op::ShiftRightArithmetic, 8),
        (Op::ShiftLeftLogical, 8),
        (Op::BitwiseAnd, 0xffffff),
    ] {
        value = def(&m, &value.operands[0]);
        assert_eq!(value.class.opcode, op);
        if n != 0 {
            assert_eq!(literal(&m, &value.operands[1]), n);
        }
    }
}

#[test]
fn signed_and_unsigned_i24_merges() {
    let m = emit(r#"
define i32 @k(i32 %x, i32 %y) {
entry:
  %a = trunc i32 %x to i24
  %b = trunc i32 %y to i24
  %lt = icmp slt i24 %a, %b
  %u = icmp ult i24 %a, %b
  %s = select i1 %lt, i24 %a, i24 %b
  br i1 %u, label %l, label %r
l:
  %c = add i24 %s, %a
  %d = sub i24 %c, %b
  %e = mul i24 %d, %s
  %f = shl i24 %e, 3
  br label %end
r:
  %g = and i24 %a, %b
  %h = or i24 %g, %s
  %j = xor i24 %h, -1
  %k = lshr i24 %j, 4
  br label %end
end:
  %v = phi i24 [ %f, %l ], [ %k, %r ]
  %out = zext i24 %v to i32
  ret i32 %out
}
"#);
    for (cmp, input) in [(Op::SLessThan, Op::ShiftRightArithmetic), (Op::ULessThan, Op::BitwiseAnd)] {
        let i = m.all_inst_iter().find(|i| i.class.opcode == cmp).unwrap();
        for operand in &i.operands {
            assert_eq!(def(&m, operand).class.opcode, input);
        }
    }
    assert!(m.all_inst_iter().any(|i| i.class.opcode == Op::Select));
    let phi = m.all_inst_iter().find(|i| i.class.opcode == Op::Phi).unwrap();
    for operand in phi.operands.iter().step_by(2) {
        let mask = def(&m, operand);
        assert_eq!(mask.class.opcode, Op::BitwiseAnd);
        assert_eq!(literal(&m, &mask.operands[1]), 0xffffff);
    }
    assert_phi_operand_types_match(&m, "i24");
}

#[test]
fn three_lane_bitcasts() {
    for bits in [24, 48] {
        let lane = bits / 3;
        let m = emit(&format!(r#"
define i{bits} @k(i{bits} %x) {{
entry:
  %v = bitcast i{bits} %x to <3 x i{lane}>
  %y = bitcast <3 x i{lane}> %v to i{bits}
  ret i{bits} %y
}}
"#));
        assert!(!m.all_inst_iter().any(|i| i.class.opcode == Op::Bitcast));
        assert_eq!(m.all_inst_iter().filter(|i| i.class.opcode == Op::CompositeExtract).count(), 3);
        assert!(m.all_inst_iter().any(|i| i.class.opcode == Op::CompositeConstruct && i.operands.len() == 3));
    }
}

fn sample(ll: &str, base: u32) {
    let m = emit(ll);
    let mut offsets = Vec::new();
    for load in m.all_inst_iter().filter(|i| i.class.opcode == Op::Load) {
        let chain = def(&m, &load.operands[0]);
        assert_eq!(chain.class.opcode, Op::InBoundsAccessChain);
        let index = def(&m, chain.operands.last().unwrap());
        assert_eq!(index.class.opcode, Op::IAdd);
        offsets.push(literal(&m, &index.operands[0]));
        let scale = def(&m, &index.operands[1]);
        assert_eq!(scale.class.opcode, Op::IMul);
        assert_eq!(literal(&m, &scale.operands[1]), 4);
    }
    assert_eq!(offsets, [base, base + 1, base + 2]);
    let finished = load_bytes(crate::translate_native_no_retry(ll, Stage::Kernel).unwrap()).unwrap();
    let bytes = finished.types_global_values.iter().find(|i| {
        i.class.opcode == Op::TypeInt && i.operands[0] == Operand::LiteralBit32(8)
    }).unwrap();
    assert_eq!(finished.all_inst_iter().filter(|i| i.class.opcode == Op::Load && i.result_type == bytes.result_id).count(), 3);
}

#[test]
fn bytes3_and_flags_golden() {
    sample(include_str!("../../../tests/fixtures/odd98/0-bytes3.ll"), 0);
    let flags = crate::translate_native_no_retry(include_str!("../../../tests/fixtures/odd98/1-flags.ll"), Stage::Kernel).unwrap();
    assert_eq!(flags.as_slice(), include_bytes!("../../../tests/fixtures/odd98/1-flags.spv"));
}

#[test]
fn fill8_at_byte_one() {
    sample(include_str!("../../../tests/fixtures/odd98/2-fill8.ll"), 1);
}

#[test]
fn extractvalue_and_aggregate_i24_are_refused() {
    let load_ll = r#"
define i32 @k(ptr addrspace(1) %p) {
entry:
  %s = load { i24, i8 }, ptr addrspace(1) %p, align 4
  %x = extractvalue { i24, i8 } %s, 0
  %z = zext i24 %x to i32
  ret i32 %z
}
"#;
    let err = emit_vulkan_spirv(load_ll).unwrap_err();
    assert!(err.contains("load requires byte-addressable storage"), "{err}");

    let extract_ll = r#"
define i32 @k({ i24, i8 } %s) {
entry:
  %x = extractvalue { i24, i8 } %s, 0
  %z = zext i24 %x to i32
  ret i32 %z
}
"#;
    let err = emit_vulkan_spirv(extract_ll).unwrap_err();
    assert!(
        err.contains("extractvalue") && err.contains("Int(24)"),
        "{err}"
    );

    let store_ll = r#"
define void @k(ptr addrspace(1) %p, { i24, i8 } %s) {
entry:
  store { i24, i8 } %s, ptr addrspace(1) %p, align 4
  ret void
}
"#;
    let err = emit_vulkan_spirv(store_ll).unwrap_err();
    assert!(err.contains("store requires byte-addressable storage"), "{err}");
}

#[test]
fn narrow_gep_index_uses_sconvert_unless_zext() {
    let signed_ll = r#"
define i32 @k(ptr addrspace(1) %p, i16 %d) {
entry:
  %b = getelementptr i8, ptr addrspace(1) %p, i32 4
  %q = getelementptr i8, ptr addrspace(1) %b, i16 %d
  %v = load i24, ptr addrspace(1) %q, align 1
  %z = zext i24 %v to i32
  ret i32 %z
}
"#;
    let m = emit(signed_ll);
    let mut offsets = Vec::new();
    for load in m.all_inst_iter().filter(|i| i.class.opcode == Op::Load) {
        let chain = def(&m, &load.operands[0]);
        assert_eq!(chain.class.opcode, Op::InBoundsAccessChain);
        let add = def(&m, chain.operands.last().unwrap());
        assert_eq!(add.class.opcode, Op::IAdd);
        offsets.push(literal(&m, &add.operands[0]));
        assert_eq!(def(&m, &add.operands[1]).class.opcode, Op::SConvert);
    }
    assert_eq!(offsets, [4, 5, 6]);

    let zext_ll = r#"
define i32 @k(ptr addrspace(1) %p, i8 %u) {
entry:
  %d = zext i8 %u to i16
  %b = getelementptr i8, ptr addrspace(1) %p, i32 4
  %q = getelementptr i8, ptr addrspace(1) %b, i16 %d
  %v = load i24, ptr addrspace(1) %q, align 1
  %z = zext i24 %v to i32
  ret i32 %z
}
"#;
    let m = emit(zext_ll);
    let mut zext_offsets = Vec::new();
    for load in m.all_inst_iter().filter(|i| i.class.opcode == Op::Load) {
        let chain = def(&m, &load.operands[0]);
        assert_eq!(chain.class.opcode, Op::InBoundsAccessChain);
        let add = def(&m, chain.operands.last().unwrap());
        assert_eq!(add.class.opcode, Op::IAdd);
        zext_offsets.push(literal(&m, &add.operands[0]));
        assert_eq!(def(&m, &add.operands[1]).class.opcode, Op::UConvert);
    }
    assert_eq!(zext_offsets, [4, 5, 6]);
    assert!(!m.all_inst_iter().any(|i| i.class.opcode == Op::SConvert));
}

#[test]
fn i1_in_struct_and_array_uses_byte_offsets() {
    let struct_ll = r#"
define i8 @k(ptr addrspace(1) %p) {
entry:
  %q = getelementptr { i1, i8 }, ptr addrspace(1) %p, i32 0, i32 1
  %v = load i8, ptr addrspace(1) %q, align 1
  ret i8 %v
}
"#;
    let m = emit(struct_ll);
    assert_eq!(byte_indices(&m, Op::Load), [1]);

    let array_ll = r#"
define i1 @k(ptr addrspace(1) %p) {
entry:
  %q = getelementptr [4 x i1], ptr addrspace(1) %p, i32 0, i32 3
  %v = load i1, ptr addrspace(1) %q, align 1
  ret i1 %v
}
"#;
    let m = emit(array_ll);
    assert_eq!(byte_indices(&m, Op::Load), [3]);

    let defs = crate::fxhash::map_from([
        (1, Instruction::new(Op::TypeBool, None, Some(1), vec![])),
        (
            2,
            Instruction::new(
                Op::TypeInt,
                None,
                Some(2),
                vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
            ),
        ),
        (
            3,
            Instruction::new(
                Op::TypeStruct,
                None,
                Some(3),
                vec![Operand::IdRef(1), Operand::IdRef(2)],
            ),
        ),
    ]);
    let rule = crate::layout::SpirvLayout::natural(None);
    assert_eq!(crate::layout::spirv_size_align(1, &defs, rule), (1, 1));
    assert_eq!(
        crate::layout::spirv_struct_member(3, 1, &defs, rule),
        Some((1, 2))
    );
}

#[test]
fn threadgroup_layout_param_and_bda_i8_keep_prior_spirv() {
    let tg_ll = r#"
target triple = "spirv-unknown-vulkan1.2"
%struct.Pair = type { i32, i32 }

define internal i32 @read_word(ptr addrspace(3) %p) {
entry:
  %v = load i32, ptr addrspace(3) %p, align 4
  ret i32 %v
}

define void @k(ptr addrspace(3) %tg, ptr addrspace(1) %out) {
entry:
  %f = getelementptr inbounds %struct.Pair, ptr addrspace(3) %tg, i64 0, i32 1
  store i32 7, ptr addrspace(3) %f, align 4
  %v = call i32 @read_word(ptr addrspace(3) %tg)
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.struct_type_info", !5, !"air.arg_type_name", !"Pair", !"air.arg_name", !"tg"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
!5 = !{i32 0, i32 4, i32 0, !"uint", !"a", i32 4, i32 4, i32 0, !"uint", !"b"}
"#;
    let tg_spv = crate::translate_native_no_retry(tg_ll, Stage::Kernel).unwrap();
    let tg = load_bytes(&tg_spv).unwrap();
    let wg_var = tg
        .types_global_values
        .iter()
        .find(|i| {
            i.class.opcode == Op::Variable
                && i.operands.first() == Some(&Operand::StorageClass(StorageClass::Workgroup))
        })
        .unwrap();
    let wg_ptr = def(&tg, &Operand::IdRef(wg_var.result_type.unwrap()));
    let wg_arr = def(&tg, &wg_ptr.operands[1]);
    assert_eq!(wg_arr.class.opcode, Op::TypeArray);
    let wg_len = literal(&tg, &wg_arr.operands[1]);
    let wg_elem = id_ref_operand(&wg_arr.operands[0]).unwrap();
    let defs: HashMap<Word, Instruction> = tg
        .types_global_values
        .iter()
        .filter_map(|i| Some((i.result_id?, i.clone())))
        .collect();
    let (elem_size, elem_align) =
        crate::layout::spirv_size_align(wg_elem, &defs, crate::layout::SpirvLayout::natural(None));
    let total_bytes = crate::layout::round_up_u32(elem_size, elem_align) * wg_len;
    assert_eq!(total_bytes, 512 * 8);
    assert_ne!(wg_len, 2048);

    let bda_i8_ll = r#"
target triple = "spirv-unknown-vulkan1.2"
%A = type { ptr addrspace(1) }

define i8 @k(ptr addrspace(2) %a) {
entry:
  %p = load ptr addrspace(1), ptr addrspace(2) %a, align 8
  %v = load i8, ptr addrspace(1) %p, align 1
  ret i8 %v
}
"#;
    let bda_i8 = emit(bda_i8_ll);
    assert!(bda_i8.all_inst_iter().any(|i| {
        if i.class.opcode != Op::Load {
            return false;
        }
        let ty = def(&bda_i8, &Operand::IdRef(i.result_type.unwrap()));
        ty.class.opcode == Op::TypeInt
            && ty.operands == [Operand::LiteralBit32(8), Operand::LiteralBit32(0)]
    }));
    assert!(!bda_i8.extensions.iter().any(|e| {
        e.operands == [Operand::LiteralString("SPV_KHR_8bit_storage".into())]
    }));
    assert!(!bda_i8.capabilities.iter().any(|c| {
        c.operands == [Operand::Capability(spirv::Capability::StorageBuffer8BitAccess)]
    }));
}

#[test]
fn chosen_address_memops_use_argument_alignment() {
    for (attr, width) in [("", 1), ("align 1 ", 1), ("align 2 ", 2), ("align 4 ", 4)] {
        for (intrinsic, args, op) in [
            ("memcpy.p1.p1", format!("ptr addrspace(1) %o, ptr addrspace(1) {attr}%p"), Op::Load),
            ("memmove.p1.p1", format!("ptr addrspace(1) {attr}%p, ptr addrspace(1) %o"), Op::Store),
            ("memset.p1", format!("ptr addrspace(1) {attr}%p, i8 0"), Op::Store),
            ("memset.p1", format!("ptr addrspace(1) {attr}%p, i8 37"), Op::Store),
        ] {
            let ll = format!(r#"
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %o, i1 %t) {{
entry:
  %x = getelementptr i8, ptr addrspace(1) %a, i64 {width}
  %p = select i1 %t, ptr addrspace(1) %x, ptr addrspace(1) %b
  call void @llvm.{intrinsic}.i64({args}, i64 4, i1 false)
  ret void
}}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !1}}
!1 = !{{}}
"#);
            let bytes = crate::chosen_pointer_bda_retry(
                &ll, Err("force fallback".into()), crate::native::emit_vulkan_spirv_all_buffers_raw_bda,
            ).unwrap();
            let m = load_bytes(bytes).unwrap();
            let accesses: Vec<_> = m.all_inst_iter().filter(|i| {
                i.class.opcode == op && def(&m, &i.operands[0]).class.opcode == Op::ConvertUToPtr
            }).collect();
            assert!(!accesses.is_empty(), "{ll}");
            for i in accesses {
                assert_eq!(i.operands.last(), Some(&Operand::LiteralBit32(width)), "{ll}");
                let value = if op == Op::Load { i } else { def(&m, &i.operands[1]) };
                let ty = def(&m, &Operand::IdRef(value.result_type.unwrap()));
                assert_eq!(ty.operands[0], Operand::LiteralBit32(width * 8), "{ll}");
            }
        }
    }
}

#[test]
fn aligned_bda_zero_memset_uses_32bit_stores() {
    let ll = r#"
target triple = "spirv-unknown-vulkan1.2"
%A = type { ptr addrspace(1) }

define void @k(ptr addrspace(2) %a) {
entry:
  %p = load ptr addrspace(1), ptr addrspace(2) %a, align 8
  call void @llvm.memset.p1.i64(ptr addrspace(1) align 4 %p, i8 0, i64 8, i1 false)
  ret void
}
declare void @llvm.memset.p1.i64(ptr addrspace(1), i8, i64, i1)
"#;
    let m = emit(ll);
    let stores: Vec<_> = m
        .all_inst_iter()
        .filter(|i| i.class.opcode == Op::Store)
        .collect();
    assert_eq!(stores.len(), 2);
    for store in stores {
        let value = def(&m, &store.operands[1]);
        let ty = def(&m, &Operand::IdRef(value.result_type.unwrap()));
        assert_eq!(ty.class.opcode, Op::TypeInt);
        assert_eq!(ty.operands[0], Operand::LiteralBit32(32));
    }
    assert!(!m.extensions.iter().any(|e| {
        e.operands == [Operand::LiteralString("SPV_KHR_8bit_storage".into())]
    }));
    assert!(!m.capabilities.iter().any(|c| {
        c.operands == [Operand::Capability(spirv::Capability::StorageBuffer8BitAccess)]
    }));
}

// Follow both the address and the stored value, including packed output words.
#[test]
fn high_product_slot_five() {
    fn inputs<'a>(m: &'a Module, start: &Operand) -> Vec<&'a Instruction> {
        let mut pending = vec![id_ref_operand(start).unwrap()];
        let mut seen = HashSet::default();
        let mut result = Vec::new();
        while let Some(id) = pending.pop() {
            if !seen.insert(id) { continue; }
            let Some(i) = m.all_inst_iter().find(|i| i.result_id == Some(id)) else { continue };
            result.push(i);
            if !matches!(i.class.opcode, Op::Load | Op::Variable) {
                pending.extend(i.operands.iter().filter_map(id_ref_operand));
            }
        }
        result
    }

    for (bits, ll) in [
        (8, include_str!("../../../tests/fixtures/pointers/h-u8.ll")),
        (16, include_str!("../../../tests/fixtures/pointers/h-u16.ll")),
        (64, include_str!("../../../tests/fixtures/pointers/h-u64.ll")),
    ] {
        let tmp = std::path::Path::new("");
        let (spv, _) = crate::translate_sanitized_native_reflected(
            ll, Stage::Kernel, tmp, whole_workgroup_options(),
        ).unwrap();
        crate::tools::spirv_val_bytes(&spv, tmp).unwrap();
        let m = load_bytes(&spv).unwrap();
        let constant = |i: &Instruction, n: u32| {
            i.class.opcode == Op::Constant && (i.operands[0] == Operand::LiteralBit32(n)
                || i.operands[0] == Operand::LiteralBit64(u64::from(n)))
        };
        assert!(m.all_inst_iter().filter(|i| i.class.opcode == Op::Store).any(|store| {
            let address = inputs(&m, &store.operands[0]);
            let value = inputs(&m, &store.operands[1]);
            let products = value.iter().filter(|i| i.class.opcode == Op::IMul).count();
            address.iter().any(|i| constant(i, 5)) && address.iter().any(|i| constant(i, 7))
                && products >= if bits == 64 { 4 } else { 1 }
                && value.iter().any(|i| i.class.opcode == Op::ShiftRightLogical
                    && constant(def(&m, &i.operands[1]), bits.min(32)))
        }), "i{bits} high product must feed o[7*i+5]");
    }
}

#[test]
fn signed_vector_high_product_adds_after_narrowing() {
    let ll = r#"
define void @main() {
entry:
  %r = call <2 x i16> @air.mad_hi.s.v2i16(<2 x i16> <i16 -2, i16 3>, <2 x i16> <i16 5, i16 -6>, <2 x i16> <i16 4, i16 9>)
  ret void
}
declare <2 x i16> @air.mad_hi.s.v2i16(<2 x i16>, <2 x i16>, <2 x i16>)
"#;
    let m = crate::passes::transform(emit(ll), Stage::Kernel, None, None, None, Some("main")).unwrap();
    let vector = m.all_inst_iter().find(|i| i.class.opcode == Op::CompositeConstruct
        && i.operands.len() == 2 && def(&m, &i.operands[0]).class.opcode == Op::IAdd).unwrap();
    for (lane, id) in vector.operands.iter().enumerate() {
        let add = def(&m, id);
        assert_eq!(def(&m, &add.operands[1]).operands[1], Operand::LiteralBit32(lane as u32));
        let narrow = def(&m, &add.operands[0]);
        assert_eq!(narrow.class.opcode, Op::SConvert);
        let shift = def(&m, &narrow.operands[0]);
        assert_eq!(shift.class.opcode, Op::ShiftRightArithmetic);
        assert_eq!(literal(&m, &shift.operands[1]), 16);
    }
}

#[test]
fn selected_i24_load_guards_both_byte_buffers() {
    let m = emit(include_str!("fixtures/t1208.ll"));
    let phi = m.all_inst_iter().find(|i| i.class.opcode == Op::Phi).unwrap();
    assert_eq!(phi.operands.len(), 4);
    let mut roots = HashSet::default();
    for (arm, base) in phi.operands.chunks_exact(2).zip([16u32, 8]) {
        assert_eq!(def(&m, &arm[0]).class.opcode, Op::BitwiseOr);
        let block = m.functions[0].blocks.iter()
            .find(|b| b.label.as_ref().unwrap().result_id == id_ref_operand(&arm[1])).unwrap();
        let mut offsets = Vec::new();
        for load in block.instructions.iter().filter(|i| i.class.opcode == Op::Load) {
            let ptr = def(&m, &load.operands[0]);
            roots.insert(id_ref_operand(&ptr.operands[0]).unwrap());
            let index = def(&m, ptr.operands.last().unwrap());
            offsets.push(literal(&m, &index.operands[0]));
            let scale = def(&m, &index.operands[1]);
            assert_eq!(scale.class.opcode, Op::IMul);
            assert_eq!(literal(&m, &scale.operands[1]), 4);
        }
        assert_eq!(offsets, [base, base + 1, base + 2]);
    }
    assert_eq!(roots.len(), 2);
}

/// Runs function `index` of the module at the widths and lanes of its SPIR-V types. Undefined shifts and divisions panic.
fn call(m: &Module, index: usize, args: &[u64]) -> u64 {
    type Lanes = (u32, Vec<u64>);
    fn shape(m: &Module, ty: Option<Word>) -> (u32, usize) {
        let ty = m.types_global_values.iter().find(|i| i.result_id == ty).unwrap();
        match (ty.class.opcode, ty.operands.as_slice()) {
            (Op::TypeBool, _) => (1, 1),
            (Op::TypeInt, [Operand::LiteralBit32(bits), ..]) => (*bits, 1),
            (Op::TypeVector, [element, Operand::LiteralBit32(lanes)]) => (shape(m, id_ref_operand(element)).0, *lanes as usize),
            (Op::TypeArray, [element, lanes]) => (shape(m, id_ref_operand(element)).0, literal(m, lanes) as usize),
            other => panic!("not an integer type: {other:?}"),
        }
    }
    let cut = |bits: u32, v: u64| v & (u64::MAX >> (64 - bits));
    let signed = |bits: u32, v: u64| ((v << (64 - bits)) as i64) >> (64 - bits);
    let label = |o: &Operand| id_ref_operand(o).unwrap();
    let mut values: HashMap<Word, Lanes> = HashMap::default();
    for i in &m.types_global_values {
        let v = match (i.class.opcode, i.operands.first()) {
            (Op::Constant, Some(Operand::LiteralBit32(v))) => vec![u64::from(*v)],
            (Op::Constant, Some(Operand::LiteralBit64(v))) => vec![*v],
            (Op::ConstantTrue, _) => vec![1],
            (Op::ConstantComposite, _) => i.operands.iter().flat_map(|o| values[&label(o)].1.clone()).collect(),
            (Op::ConstantNull | Op::ConstantFalse | Op::Undef, _) => vec![0; shape(m, i.result_type).1],
            _ => continue,
        };
        values.insert(i.result_id.unwrap(), (shape(m, i.result_type).0, v));
    }
    let f = &m.functions[index];
    for (p, v) in f.parameters.iter().zip(args) {
        values.insert(p.result_id.unwrap(), (shape(m, p.result_type).0, vec![*v]));
    }
    let (mut at, mut from) = (f.blocks[0].label.as_ref().unwrap().result_id.unwrap(), 0);
    loop {
        let block = f.blocks.iter().find(|b| b.label.as_ref().unwrap().result_id == Some(at)).unwrap();
        let mut next = 0;
        for i in &block.instructions {
            let o = &i.operands;
            let whole = |n: usize| &values[&label(&o[n])];
            let scalar = |n: usize| whole(n).1[0];
            let index = |n: usize| match o[n] { Operand::LiteralBit32(v) => v as usize, _ => panic!("lane") };
            match i.class.opcode {
                Op::SelectionMerge => continue,
                Op::Branch => { next = label(&o[0]); continue }
                Op::BranchConditional => { next = label(&o[if scalar(0) != 0 { 1 } else { 2 }]); continue }
                Op::Switch => {
                    let case = o[2..].chunks(2).find(|c| match c[0] {
                        Operand::LiteralBit32(v) => u64::from(v) == scalar(0),
                        Operand::LiteralBit64(v) => v == scalar(0),
                        _ => panic!("case literal"),
                    });
                    next = label(case.map_or(&o[1], |c| &c[1]));
                    continue;
                }
                Op::ReturnValue => return scalar(0),
                _ => {}
            }
            let (bits, lanes) = shape(m, i.result_type);
            let v = match i.class.opcode {
                Op::Phi => values[&label(&o.chunks(2).find(|p| label(&p[1]) == from).unwrap()[0])].1.clone(),
                Op::CompositeConstruct => o.iter().flat_map(|o| values[&label(o)].1.clone()).collect(),
                Op::CompositeExtract => vec![whole(0).1[index(1)]],
                Op::CompositeInsert => {
                    let mut lanes = whole(1).1.clone();
                    lanes[index(2)] = scalar(0);
                    lanes
                }
                op => (0..lanes).map(|lane| {
                    let get = |n: usize| {
                        let (bits, v) = whole(n);
                        assert_eq!(v.len(), lanes, "{op:?}");
                        (*bits, v[lane])
                    };
                    match op {
                        Op::CopyObject | Op::UConvert => get(0).1,
                        Op::SConvert => signed(get(0).0, get(0).1) as u64,
                        Op::Select => get(if get(0).1 != 0 { 1 } else { 2 }).1,
                        Op::BitCount | Op::BitReverse => {
                            let (bits, v) = get(0);
                            assert_eq!(bits, 32, "{op:?} takes 32 bits");
                            if op == Op::BitCount { v.count_ones().into() } else { (v as u32).reverse_bits().into() }
                        }
                        Op::ExtInst => {
                            let Operand::LiteralExtInstInteger(which) = o[1] else { panic!() };
                            let (bits, v) = get(2);
                            if which == GlslStd450Op::SAbs as u32 {
                                signed(bits, v).unsigned_abs()
                            } else {
                                assert_eq!(bits, 32, "find takes 32 bits");
                                let msb = which == GlslStd450Op::FindUMsb as u32;
                                assert!(msb || which == GlslStd450Op::FindILsb as u32);
                                if v == 0 { u64::MAX } else if msb { u64::from(v.ilog2()) } else { u64::from(v.trailing_zeros()) }
                            }
                        }
                        op => {
                            let ((bits, a), (other, b)) = (get(0), get(1));
                            assert_eq!(bits, other, "{op:?}");
                            let (sa, sb) = (signed(bits, a), signed(bits, b));
                            let shift = || { assert!(b < u64::from(bits), "{op:?} by {b} in {bits} bits"); b as u32 };
                            match op {
                                Op::IAdd => a.wrapping_add(b),
                                Op::ISub => a.wrapping_sub(b),
                                Op::IMul => a.wrapping_mul(b),
                                Op::UMod => a % b,
                                Op::BitwiseAnd | Op::LogicalAnd => a & b,
                                Op::BitwiseOr | Op::LogicalOr => a | b,
                                Op::BitwiseXor => a ^ b,
                                Op::ShiftLeftLogical => a << shift(),
                                Op::ShiftRightLogical => a >> shift(),
                                Op::ShiftRightArithmetic => (sa >> shift()) as u64,
                                Op::IEqual => (a == b).into(),
                                Op::INotEqual => (a != b).into(),
                                Op::ULessThan => (a < b).into(),
                                Op::ULessThanEqual => (a <= b).into(),
                                Op::UGreaterThan => (a > b).into(),
                                Op::UGreaterThanEqual => (a >= b).into(),
                                Op::SLessThan => (sa < sb).into(),
                                Op::SLessThanEqual => (sa <= sb).into(),
                                Op::SGreaterThan => (sa > sb).into(),
                                Op::SGreaterThanEqual => (sa >= sb).into(),
                                other => panic!("{other:?} is not evaluated"),
                            }
                        }
                    }
                }).collect::<Vec<_>>(),
            };
            assert_eq!(v.len(), lanes, "{:?}", i.class.opcode);
            values.insert(i.result_id.unwrap(), (bits, v.into_iter().map(|v| cut(bits, v)).collect()));
        }
        (from, at) = (at, next);
    }
}

/// The value of an operation on iN: width, both operands and the signed readings of them.
type Model = fn(n: u32, a: u64, b: u64, sa: i128, sb: i128) -> i128;

/// Compares each operation with its model for i2 to i64. `T` stands for the type; %a, %b are the operands and %r the result.
fn check_widths(ops: &[(&str, Model)]) {
    for n in 2..=64u32 {
        let ty = format!("i{n}");
        let (narrow, widen) = if n == 64 { ("add i64 0, ", "") } else { ("trunc i64 ", " to T") };
        let mut ll = String::new();
        for (k, (body, _)) in ops.iter().enumerate() {
            let out = if n == 64 { "%o = add i64 0, %r" } else { "%o = zext T %r to i64" };
            ll += &format!("define i64 @k{k}(i64 %x, i64 %y) {{\nentry:\n  %a = {narrow}%x{widen}\n  %b = {narrow}%y{widen}\n{body}\n  {out}\n  ret i64 %o\n}}\n").replace('T', &ty).replace("sext i64 %a to i64", "add i64 %a, 0");
        }
        for name in ["umax", "umin", "smax", "smin", "uadd.sat", "usub.sat", "sadd.sat", "ssub.sat"] {
            ll += &format!("declare {ty} @llvm.{name}.{ty}({ty}, {ty})\n");
        }
        for name in ["abs", "cttz", "ctlz"] {
            ll += &format!("declare {ty} @llvm.{name}.{ty}({ty}, i1)\n");
        }
        ll += &format!("declare {ty} @llvm.bitreverse.{ty}({ty})\ndeclare {ty} @llvm.ctpop.{ty}({ty})\ndeclare {ty} @llvm.fshl.{ty}({ty}, {ty}, {ty})\ndeclare {ty} @llvm.fshr.{ty}({ty}, {ty}, {ty})\n");
        let m = emit(&ll);
        assert_eq!(m.functions.len(), ops.len());
        let max = u64::MAX >> (64 - n);
        let half = 1u64 << (n - 1);
        let mut samples = vec![0, 1, 2, 3, 5, u64::from(n) - 1, max, max - 1, half, half - 1, half + 1, half | half >> 1, 0x9e37_79b9_7f4a_7c15, 0x2545_f491_4f6c_dd1d];
        samples.iter_mut().for_each(|v| *v &= max);
        samples.sort();
        samples.dedup();
        // The bits above N of the 64-bit inputs must not matter.
        let dirt = !max & 0xa5a5_a5a5_a5a5_a5a5;
        for (k, (body, model)) in ops.iter().enumerate() {
            for &a in &samples {
                for &b in &samples {
                    if [" shl ", " lshr ", " ashr "].iter().any(|op| body.contains(op)) && b >= u64::from(n) {
                        continue;
                    }
                    let s = |v: u64| i128::from(((v << (64 - n)) as i64) >> (64 - n));
                    let want = model(n, a, b, s(a), s(b)) as u64 & max;
                    assert_eq!(call(&m, k, &[a | dirt, b | dirt]), want, "i{n}, a = {a}, b = {b}:\n{body}");
                }
            }
        }
    }
}

#[test]
fn every_width_min_max_and_abs() {
    check_widths(&[
        ("%r = call T @llvm.umax.T(T %a, T %b)", |_, a, b, _, _| a.max(b).into()),
        ("%r = call T @llvm.umin.T(T %a, T %b)", |_, a, b, _, _| a.min(b).into()),
        ("%r = call T @llvm.smax.T(T %a, T %b)", |_, _, _, a, b| a.max(b)),
        ("%r = call T @llvm.smin.T(T %a, T %b)", |_, _, _, a, b| a.min(b)),
        ("%r = call T @llvm.smax.T(T %a, T -1)", |_, _, _, a, _| a.max(-1)),
        ("%r = call T @llvm.abs.T(T %a, i1 false)", |_, _, _, a, _| a.abs()),
    ]);
}

#[test]
fn every_width_saturates() {
    check_widths(&[
        ("%r = call T @llvm.uadd.sat.T(T %a, T %b)", |n, a, b, _, _| (i128::from(a) + i128::from(b)).min((1 << n) - 1)),
        ("%r = call T @llvm.usub.sat.T(T %a, T %b)", |_, a, b, _, _| a.saturating_sub(b).into()),
        ("%r = call T @llvm.sadd.sat.T(T %a, T %b)", |n, _, _, a, b| (a + b).clamp(-(1 << (n - 1)), (1 << (n - 1)) - 1)),
        ("%r = call T @llvm.ssub.sat.T(T %a, T %b)", |n, _, _, a, b| (a - b).clamp(-(1 << (n - 1)), (1 << (n - 1)) - 1)),
    ]);
}

#[test]
fn every_width_counts_bits() {
    check_widths(&[
        ("%r = call T @llvm.ctpop.T(T %a)", |_, a, _, _, _| a.count_ones().into()),
        ("%r = call T @llvm.cttz.T(T %a, i1 false)", |n, a, _, _, _| a.trailing_zeros().min(n).into()),
        ("%r = call T @llvm.ctlz.T(T %a, i1 false)", |n, a, _, _, _| (a.leading_zeros() + n - 64).into()),
        ("%r = call T @llvm.bitreverse.T(T %a)", |n, a, _, _, _| (a.reverse_bits() >> (64 - n)).into()),
    ]);
}

#[test]
fn every_width_funnel_shifts() {
    check_widths(&[
        ("%r = call T @llvm.fshl.T(T %a, T %b, T %b)", |n, a, b, _, _| {
            let both = u128::from(a) << n | u128::from(b);
            ((both << (b % u64::from(n))) >> n) as u64 as i128
        }),
        ("%r = call T @llvm.fshr.T(T %a, T %b, T %b)", |n, a, b, _, _| {
            let both = u128::from(a) << n | u128::from(b);
            (both >> (b % u64::from(n))) as u64 as i128
        }),
    ]);
}

#[test]
fn every_width_arithmetic_and_control() {
    check_widths(&[
        ("%r = add T %a, %b", |_, a, b, _, _| i128::from(a) + i128::from(b)),
        ("%r = sub T %a, %b", |_, a, b, _, _| i128::from(a) - i128::from(b)),
        ("%r = mul T %a, %b", |_, a, b, _, _| a.wrapping_mul(b).into()),
        ("%r = and T %a, %b", |_, a, b, _, _| (a & b).into()),
        ("%r = or T %a, %b", |_, a, b, _, _| (a | b).into()),
        ("%r = xor T %a, %b", |_, a, b, _, _| (a ^ b).into()),
        ("%r = shl T %a, %b", |_, a, b, _, _| (a << b).into()),
        ("%r = lshr T %a, %b", |_, a, b, _, _| (a >> b).into()),
        ("%r = ashr T %a, %b", |_, _, b, a, _| a >> b),
        ("%q = icmp slt T %a, %b\n%r = select i1 %q, T %a, T 1", |_, _, _, a, b| if a < b { a } else { 1 }),
        ("%q = icmp sge T %a, %b\n%r = zext i1 %q to T", |_, _, _, a, b| (a >= b).into()),
        ("%q = icmp ule T %a, %b\n%r = sext i1 %q to T", |_, a, b, _, _| -i128::from(a <= b)),
        ("%q = icmp sgt T %a, -1\n%r = zext i1 %q to T", |_, _, _, a, _| (a > -1).into()),
        ("%w = sext T %a to i64\n%q = icmp slt i64 %w, 0\n%r = zext i1 %q to T", |_, _, _, a, _| (a < 0).into()),
        ("switch T %a, label %d [\n T -1, label %p\n T 1, label %q\n]\np:\n%m = mul T %b, 3\nbr label %e\nq:\n%s = ashr T %b, 1\nbr label %e\nd:\nbr label %e\ne:\n%r = phi T [ %m, %p ], [ %s, %q ], [ -2, %d ]",
            |n, a, b, _, sb| if a == u64::MAX >> (64 - n) { i128::from(b) * 3 } else if a == 1 { sb >> 1 } else { -2 }),
    ]);
}

/// Each lane of each helper, for the vector shapes of Metal and for the wider ones that are arrays in SPIR-V.
#[test]
fn every_vector_shape_of_the_integer_helpers() {
    let fsh = |n: u32, a: u64, b: u64, left: bool| {
        let (both, by) = (u128::from(a) << n | u128::from(b), b % u64::from(n));
        (if left { (both << by) >> n } else { both >> by }) as u64
    };
    for n in [8u32, 16, 32, 64] {
        let max = u64::MAX >> (64 - n);
        let s = |v: u64| i128::from(((v << (64 - n)) as i64) >> (64 - n));
        let limit = |v: i128| v.clamp(-(1 << (n - 1)), (1 << (n - 1)) - 1) as u64;
        let model = |name: &str, a: u64, b: u64| max & match name {
            "umax" => a.max(b),
            "umin" => a.min(b),
            "smax" => s(a).max(s(b)) as u64,
            "smin" => s(a).min(s(b)) as u64,
            "uadd.sat" => (u128::from(a) + u128::from(b)).min(max.into()) as u64,
            "usub.sat" => a.saturating_sub(b),
            "sadd.sat" => limit(s(a) + s(b)),
            "ssub.sat" => limit(s(a) - s(b)),
            "fshl" => fsh(n, a, b, true),
            "fshr" => fsh(n, a, b, false),
            "abs" => s(a).unsigned_abs() as u64,
            "cttz" => a.trailing_zeros().min(n).into(),
            "ctlz" => (a.leading_zeros() + n - 64).into(),
            "ctpop" => a.count_ones().into(),
            _ => a.reverse_bits() >> (64 - n),
        };
        let names = ["umax", "umin", "smax", "smin", "uadd.sat", "usub.sat", "sadd.sat", "ssub.sat", "fshl", "fshr", "abs", "cttz", "ctlz", "ctpop", "bitreverse"];
        for lanes in [2u64, 3, 4, 8, 16] {
            let (v, t) = (format!("<{lanes} x i{n}>"), format!("i{n}"));
            // lane k holds x + 3k and y + 5k; the result is a hash that depends on the order of the lanes
            let mut fill = String::new();
            for (value, input, step) in [("a", "x", 3), ("b", "y", 5)] {
                for k in 0..lanes {
                    let from = if k == 0 { "undef".into() } else { format!("%{value}{}", k - 1) };
                    let to = if k + 1 == lanes { format!("%{value}") } else { format!("%{value}{k}") };
                    fill += &format!("  %{value}w{k} = add i64 %{input}, {}\n", k * step);
                    let lane = if n == 64 { format!("%{value}w{k}") } else {
                        fill += &format!("  %{value}t{k} = trunc i64 %{value}w{k} to {t}\n");
                        format!("%{value}t{k}")
                    };
                    fill += &format!("  {to} = insertelement {v} {from}, {t} {lane}, i32 {k}\n");
                }
            }
            let mut hash = String::new();
            for k in 0..lanes {
                hash += &format!("  %e{k} = extractelement {v} %r, i32 {k}\n");
                let lane = if n == 64 { format!("%e{k}") } else {
                    hash += &format!("  %z{k} = zext {t} %e{k} to i64\n");
                    format!("%z{k}")
                };
                let before = if k == 0 { "7".into() } else { format!("%h{}", k - 1) };
                hash += &format!("  %m{k} = mul i64 {before}, 31\n  %h{k} = add i64 %m{k}, {lane}\n");
            }
            let (mut ll, mut declared) = (String::new(), String::new());
            for name in names {
                let (args, types) = match name {
                    "fshl" | "fshr" => (format!("{v} %a, {v} %b, {v} %b"), format!("{v}, {v}, {v}")),
                    "abs" | "cttz" | "ctlz" => (format!("{v} %a, i1 false"), format!("{v}, i1")),
                    "ctpop" | "bitreverse" => (format!("{v} %a"), v.clone()),
                    _ => (format!("{v} %a, {v} %b"), format!("{v}, {v}")),
                };
                ll += &format!("define i64 @{name}(i64 %x, i64 %y) {{\nentry:\n{fill}  %r = call {v} @llvm.{name}.v{lanes}{t}({args})\n{hash}  ret i64 %h{}\n}}\n", lanes - 1);
                declared += &format!("declare {v} @llvm.{name}.v{lanes}{t}({types})\n");
            }
            let m = emit(&(ll + &declared));
            let half = 1u64 << (n - 1);
            for (k, name) in names.into_iter().enumerate() {
                for (x, y) in [(0, 0), (1, max), (max, 1), (half, half - 1), (half - 4, half + 2), (0x9e37_79b9_7f4a_7c15, 0x2545_f491_4f6c_dd1d), (max - 9, 7)] {
                    let want = (0..lanes).fold(7u64, |h, k| {
                        h.wrapping_mul(31).wrapping_add(model(name, x.wrapping_add(k * 3) & max, y.wrapping_add(k * 5) & max))
                    });
                    assert_eq!(call(&m, k, &[x, y]), want, "{name}.v{lanes}{t}, x = {x}, y = {y}");
                }
            }
        }
    }
}

#[test]
fn oversized_store_literal_reaches_the_typed_graph_as_resolved_operands() {
    use crate::native::ir::{LlModule, LlType, LlValue};

    let ll = r#"
define void @k(ptr addrspace(1) %p) {
entry:
  store i136 340282366920938463463374607431768211457, ptr addrspace(1) %p, align 1
  ret void
}
"#;
    let lowered = crate::native::lower_air_text(ll);
    let module = LlModule::parse(&lowered).unwrap();
    let stores: Vec<_> = module.functions[0]
        .carrier_insts()
        .filter_map(|inst| inst.store().as_deref())
        .map(|(v, _)| (v.ty.clone(), v.value.clone()))
        .collect();
    let word = |v| (LlType::Int(32), LlValue::Int(v));
    assert_eq!(stores, [word(1), word(0), word(0), word(0), (LlType::Int(8), LlValue::Int(1))]);
}

#[test]
fn an_odd_width_uses_the_leading_bytes_of_a_local_record() {
    let ll = r#"
%R = type <{ [7 x i8], i32 }>
define i64 @k() {
entry:
  %p = alloca %R, align 8
  store i56 123, ptr %p, align 8
  %v = load i56, ptr %p, align 8
  %r = zext i56 %v to i64
  ret i64 %r
}
"#;
    let module = emit(ll);
    for op in [Op::Load, Op::Store] {
        assert_eq!(byte_indices(&module, op), (0..7).collect::<Vec<_>>());
    }
    let short = ll.replace("[7 x i8]", "[6 x i8]");
    // the field is too short for it, so the whole record becomes bytes and the seventh one is the low byte of the i32
    assert!(emit_vulkan_spirv(&short).is_ok());
}

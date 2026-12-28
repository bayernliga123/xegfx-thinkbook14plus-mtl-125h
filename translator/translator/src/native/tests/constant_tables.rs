use super::super::emit_vulkan_spirv;
use super::{load_bytes, Module, Op, Operand, StorageClass};
use crate::spirv_module::Instruction;

/// The emitter leaves AIR builtins as calls; a later pass turns this one into OpConvertFToU.
fn float_to_uint_input<'a>(m: &Module, convert: &'a Instruction) -> &'a Operand {
    assert_eq!(convert.class.opcode, Op::FunctionCall);
    assert!(m.debug_names.iter().any(|name| name.class.opcode == Op::Name && name.operands.first() == convert.operands.first()
        && matches!(&name.operands[1], Operand::LiteralString(n) if n.contains("air.convert.u.i32.f.f32"))));
    &convert.operands[1]
}

fn emit(ll: &str) -> Module {
    load_bytes(emit_vulkan_spirv(ll).expect("emit table kernel")).unwrap()
}

fn def<'a>(m: &'a Module, operand: &Operand) -> &'a Instruction {
    let Operand::IdRef(id) = *operand else { panic!("expected id") };
    m.all_inst_iter().find(|i| i.result_id == Some(id)).unwrap()
}

fn count(m: &Module, op: Op) -> usize {
    m.all_inst_iter().filter(|i| i.class.opcode == op).count()
}

fn assert_no_pointer_phis(m: &Module) {
    let pointers: Vec<_> = m.all_inst_iter().filter(|i| i.class.opcode == Op::TypePointer)
        .filter_map(|i| i.result_id).collect();
    assert!(!m.all_inst_iter().any(|i| i.class.opcode == Op::Phi
        && i.result_type.is_some_and(|ty| pointers.contains(&ty))));
}

fn table_selector<'a>(m: &'a Module, select: &Instruction) -> &'a Instruction {
    let check = def(m, &select.operands[0]);
    assert_eq!(check.class.opcode, Op::IEqual);
    def(m, &check.operands[0])
}

fn selected_walks<const N: usize>(m: &Module, mut limits: [u64; N]) -> Vec<(&Instruction, &Instruction)> {
    assert_no_pointer_phis(m);
    limits.sort_unstable();
    m.all_inst_iter().filter(|i| i.class.opcode == Op::Select
        && def(m, &i.operands[1]).class.opcode == Op::Load
        && def(m, &i.operands[0]).class.opcode == Op::IEqual
        && def(m, &def(m, &i.operands[0]).operands[1]).operands == [Operand::LiteralBit32(0)])
        .filter_map(|select| {
            let selector = table_selector(m, select);
            let mut loads = Vec::new();
            let mut value = select;
            while value.class.opcode == Op::Select {
                assert_eq!(table_selector(m, value).result_id, selector.result_id);
                let number = def(m, &def(m, &value.operands[0]).operands[1]);
                assert_eq!(number.operands, [Operand::LiteralBit32(loads.len() as u32)]);
                loads.push(def(m, &value.operands[1]));
                value = def(m, &value.operands[2]);
            }
            loads.push(value);
            if loads.len() != N {
                return None;
            }
            let mut roots = Vec::new();
            let mut bounds = Vec::new();
            let mut indices = Vec::new();
            let mut members = None;
            for load in loads {
                assert_eq!(load.class.opcode, Op::Load);
                let chain = def(m, &load.operands[0]);
                assert_eq!(chain.class.opcode, Op::InBoundsAccessChain);
                assert_eq!(*members.get_or_insert(&chain.operands[2..]), &chain.operands[2..]);
                let root = def(m, &chain.operands[0]);
                assert_eq!(root.operands[0], Operand::StorageClass(StorageClass::Private));
                assert!(!roots.contains(&root.result_id));
                roots.push(root.result_id);
                let ptr = def(m, &Operand::IdRef(root.result_type.unwrap()));
                let array = def(m, &ptr.operands[1]);
                assert_eq!(array.class.opcode, Op::TypeArray);
                let len = def(m, &array.operands[1]);
                let bound = def(m, &chain.operands[1]);
                assert_eq!(bound.class.opcode, Op::Select);
                let check = def(m, &bound.operands[0]);
                assert_eq!(check.class.opcode, Op::ULessThan);
                assert_eq!(check.operands.as_slice(), &bound.operands[1..]);
                let Operand::LiteralBit64(last) = def(m, &bound.operands[2]).operands[0] else { panic!("missing bound") };
                assert_eq!(len.operands, [Operand::LiteralBit32(last as u32 + 1)]);
                bounds.push(last);
                indices.push(def(m, &bound.operands[1]));
            }
            bounds.sort_unstable();
            assert_eq!(bounds, limits);
            assert_eq!(indices[0].class.opcode, Op::Phi);
            assert!(indices.iter().all(|i| i.result_id == indices[0].result_id));
            Some((select, indices[0]))
        }).collect()
}

fn struct_walk<const N: usize, const F: usize>(m: &Module, limits: [u64; N]) -> [&Instruction; F] {
    let walks = selected_walks(m, limits);
    assert_eq!(walks.len(), F);
    let (first, index) = walks[0];
    assert_eq!(walk_step(m, index).operands, [Operand::LiteralBit64(1)]);
    let mut fields = [None; F];
    for (select, phi) in walks {
        assert_eq!(phi.result_id, index.result_id);
        assert_eq!(table_selector(m, select).result_id, table_selector(m, first).result_id);
        let load = def(m, &select.operands[1]);
        let chain = def(m, &load.operands[0]);
        let Operand::LiteralBit32(field) = def(m, &chain.operands[2]).operands[0] else { panic!("expected field") };
        assert!(fields[field as usize].replace(select).is_none());
    }
    fields.map(Option::unwrap)
}

fn output_values(m: &Module) -> [&Instruction; 2] {
    // Builtins that are not lowered yet stand before the entry as functions of their own.
    let output = m.functions.iter().max_by_key(|f| f.parameters.len()).unwrap().parameters[2].result_id;
    let mut values = [None; 2];
    for store in m.all_inst_iter().filter(|i| i.class.opcode == Op::Store) {
        let ptr = def(m, &store.operands[0]);
        let slot = if ptr.result_id == output {
            0
        } else {
            assert!(matches!(ptr.class.opcode, Op::PtrAccessChain | Op::InBoundsAccessChain | Op::AccessChain));
            assert_eq!(def(m, &ptr.operands[0]).result_id, output);
            match def(m, ptr.operands.last().unwrap()).operands[0] {
                Operand::LiteralBit32(n) => n as usize,
                Operand::LiteralBit64(n) => usize::try_from(n).unwrap(),
                _ => panic!("expected a constant output index"),
            }
        };
        assert!(values[slot].replace(def(m, &store.operands[1])).is_none());
    }
    values.map(Option::unwrap)
}

fn walk_step<'a>(m: &'a Module, phi: &Instruction) -> &'a Instruction {
    let mut step = def(m, &phi.operands[2]);
    if step.class.opcode == Op::CopyObject {
        step = def(m, &step.operands[0]);
    }
    assert_eq!(step.class.opcode, Op::IAdd);
    assert_eq!(def(m, &step.operands[0]).result_id, phi.result_id);
    def(m, &step.operands[1])
}

fn assert_selected_input(m: &Module, input: &Operand, select: &Instruction) {
    let mut value = def(m, input);
    while matches!(value.class.opcode, Op::UConvert | Op::CopyObject) {
        value = def(m, &value.operands[0]);
    }
    assert_eq!(value.result_id, select.result_id);
}

#[test]
fn q02_switch_carries_the_table_number_past_the_start_offset() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk02.ll"));
    let walks = selected_walks(&m, [6, 12, 9]);
    assert_eq!(walks.len(), 1);
    let (select, index) = walks[0];
    let number = table_selector(&m, select);
    assert_eq!(number.class.opcode, Op::Phi);
    assert_ne!(number.result_id, index.result_id);
    assert_eq!(def(&m, &index.operands[0]).class.opcode, Op::UConvert);
    assert_eq!(walk_step(&m, index).operands, [Operand::LiteralBit64(2)]);
    let [sum, weighted] = output_values(&m);
    let add = def(&m, &sum.operands[0]);
    assert_selected_input(&m, &add.operands[1], select);
    let acc = def(&m, &weighted.operands[1]);
    assert_selected_input(&m, &def(&m, &acc.operands[0]).operands[1], select);
}

#[test]
fn undef_resets_both_numbers_in_a_backedge_phi() {
    let m = emit(r#"
@a = internal addrspace(2) constant [4 x i32] zeroinitializer
@b = internal addrspace(2) constant [6 x i32] zeroinitializer
define i32 @main(i1 %x, i1 %move, i1 %done) {
entry:
  %base = select i1 %x, ptr addrspace(2) @a, ptr addrspace(2) @b
  br label %loop
loop:
  %p = phi ptr addrspace(2) [ %base, %entry ], [ %next, %join ]
  %v = load i32, ptr addrspace(2) %p
  br i1 %move, label %step, label %join
step:
  %advance = getelementptr i32, ptr addrspace(2) %p, i64 1
  br label %join
join:
  %next = phi ptr addrspace(2) [ undef, %loop ], [ %advance, %step ]
  br i1 %done, label %exit, label %loop
exit:
  ret i32 %v
}
"#);
    let (select, index) = selected_walks(&m, [3, 5])[0];
    let number = table_selector(&m, select);
    assert_eq!(number.class.opcode, Op::Phi);
    let next_number = def(&m, &number.operands[2]);
    let next_index = def(&m, &index.operands[2]);
    assert_eq!(next_number.class.opcode, Op::Phi);
    assert_eq!(next_index.class.opcode, Op::Phi);
    assert_eq!(next_number.operands[1], next_index.operands[1]);
    assert_eq!(def(&m, &next_number.operands[0]).result_id, number.result_id);
    assert_eq!(def(&m, &next_number.operands[2]).operands, [Operand::LiteralBit32(0)]);
    assert_eq!(def(&m, &next_index.operands[2]).operands, [Operand::LiteralBit64(0)]);
}

#[test]
fn independent_choices_reconcile_numbers_on_their_own_edges() {
    let m = emit(r#"
@a = internal addrspace(2) constant [4 x i32] zeroinitializer
@b = internal addrspace(2) constant [5 x i32] zeroinitializer
@c = internal addrspace(2) constant [6 x i32] zeroinitializer
define i32 @main(i1 %x, i32 %n) {
entry:
  br i1 %x, label %left, label %right
left:
  %y = icmp eq i32 %n, 1
  %ab = select i1 %y, ptr addrspace(2) @a, ptr addrspace(2) @b
  %l = getelementptr i32, ptr addrspace(2) %ab, i64 1
  br label %join
right:
  %z = icmp eq i32 %n, 2
  %cb = select i1 %z, ptr addrspace(2) @c, ptr addrspace(2) @b
  %r = getelementptr i32, ptr addrspace(2) %cb, i64 2
  br label %join
join:
  %p = phi ptr addrspace(2) [ %l, %left ], [ %r, %right ]
  %v = load i32, ptr addrspace(2) %p
  ret i32 %v
}
"#);
    let (select, index) = selected_walks(&m, [3, 4, 5])[0];
    let number = table_selector(&m, select);
    assert_eq!(number.class.opcode, Op::Phi);
    for (slot, start, yes) in [(0, 1, 0), (2, 2, 2)] {
        assert_eq!(number.operands[slot + 1], index.operands[slot + 1]);
        assert_eq!(def(&m, &index.operands[slot]).operands, [Operand::LiteralBit64(start)]);
        let choice = def(&m, &number.operands[slot]);
        assert_eq!(choice.class.opcode, Op::Select);
        assert_eq!(def(&m, &choice.operands[1]).operands, [Operand::LiteralBit32(yes)]);
        assert_eq!(def(&m, &choice.operands[2]).operands, [Operand::LiteralBit32(1)]);
    }
}

#[test]
fn a_table_phi_refuses_a_different_element_stride() {
    let ll = r#"
@a = internal addrspace(2) constant [3 x i32] zeroinitializer
@b = internal addrspace(2) constant [4 x i16] zeroinitializer
define i32 @main(i1 %x, i64 %i) {
entry:
  br i1 %x, label %left, label %join
left:
  br label %join
join:
  %p = phi ptr addrspace(2) [ @a, %entry ], [ @b, %left ]
  %q = getelementptr i32, ptr addrspace(2) %p, i64 %i
  %v = load i32, ptr addrspace(2) %q
  ret i32 %v
}
"#;
    emit_vulkan_spirv(ll).expect_err("incompatible table elements");
    emit_vulkan_spirv(&ll.replace("4 x i16", "4 x float")).expect_err("different types of equal stride");
}

#[test]
fn q03_switch_reads_each_byte_table_once() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk03.ll"));
    let walks = selected_walks(&m, [7, 10, 13]);
    assert_eq!(walks.len(), 1);
    let (select, index) = walks[0];
    let start = def(&m, &index.operands[0]);
    assert_eq!(start.class.opcode, Op::UConvert);
    assert_eq!(def(&m, &start.operands[0]).class.opcode, Op::BitwiseAnd);
    assert_eq!(walk_step(&m, index).operands, [Operand::LiteralBit64(1)]);
    let [hash, weighted] = output_values(&m);
    assert_selected_input(&m, &hash.operands[1], select);
    let add = def(&m, &weighted.operands[1]);
    assert_selected_input(&m, &def(&m, &add.operands[0]).operands[1], select);
}

#[test]
fn q05_walks_the_selected_word_table() {
    let m = emit(r#"
@a = internal addrspace(2) constant [16 x i32] zeroinitializer
@b = internal addrspace(2) constant [16 x i32] zeroinitializer
define void @main(i1 %x, i32 %n, ptr addrspace(1) %o, i1 %done) {
entry:
  %base = select i1 %x, ptr addrspace(2) @a, ptr addrspace(2) @b
  %twice = shl i32 %n, 1
  %i = zext i32 %twice to i64
  %start = getelementptr i32, ptr addrspace(2) %base, i64 %i
  br label %loop
loop:
  %p = phi ptr addrspace(2) [ %start, %entry ], [ %next, %loop ]
  %v = load i32, ptr addrspace(2) %p
  %next = getelementptr i32, ptr addrspace(2) %p, i64 1
  br i1 %done, label %exit, label %loop
exit:
  %sum = add i32 %v, %n
  %mul = mul i32 %v, %n
  %acc = add i32 %mul, %n
  %y = xor i32 %n, %acc
  store i32 %sum, ptr addrspace(1) %o
  %o1 = getelementptr i32, ptr addrspace(1) %o, i64 1
  store i32 %y, ptr addrspace(1) %o1
  ret void
}
"#);
    let walks = selected_walks(&m, [15, 15]);
    assert_eq!(walks.len(), 1);
    let (select, phi) = walks[0];
    assert_eq!(def(&m, &select.operands[0]).class.opcode, Op::IEqual);
    let start = def(&m, &phi.operands[0]);
    assert_eq!(start.class.opcode, Op::UConvert);
    assert_eq!(def(&m, &start.operands[0]).class.opcode, Op::ShiftLeftLogical);
    assert_eq!(walk_step(&m, phi).operands, [Operand::LiteralBit64(1)]);
    let [sum, weighted] = output_values(&m);
    assert_eq!(sum.class.opcode, Op::IAdd);
    assert_selected_input(&m, &sum.operands[0], select);
    assert_eq!(weighted.class.opcode, Op::BitwiseXor);
    let acc = def(&m, &weighted.operands[1]);
    assert_selected_input(&m, &def(&m, &acc.operands[0]).operands[0], select);
}

#[test]
fn q05_switch_steps_whole_structs_and_reads_four_fields() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk05.ll"));
    let [key, weight, flag, pad] = struct_walk(&m, [9, 4, 7]);
    let [sum, weighted] = output_values(&m);
    let acc = def(&m, &sum.operands[1]);
    let add = def(&m, &acc.operands[0]);
    assert_selected_input(&m, &def(&m, &add.operands[0]).operands[0], key);
    assert_selected_input(&m, &acc.operands[1], weight);
    assert_selected_input(&m, &def(&m, &weighted.operands[1]).operands[1], flag);
    assert_selected_input(&m, &def(&m, &weighted.operands[0]).operands[1], pad);
}

#[test]
fn q06_selects_the_start_before_adding_the_byte_offset() {
    for (last, offset) in [(23, 3), (31, 11)] {
        let len = last + 1;
        let m = emit(&format!(r#"
@a = internal addrspace(2) constant [{len} x i8] zeroinitializer
@b = internal addrspace(2) constant [24 x i8] zeroinitializer
define void @main(i1 %x, i32 %n, ptr addrspace(1) %o, i1 %done) {{
entry:
  %a0 = getelementptr [{len} x i8], ptr addrspace(2) @a, i64 0, i64 {offset}
  %b0 = getelementptr [24 x i8], ptr addrspace(2) @b, i64 0, i64 3
  %base = select i1 %x, ptr addrspace(2) %a0, ptr addrspace(2) %b0
  %i = zext i32 %n to i64
  %start = getelementptr i8, ptr addrspace(2) %base, i64 %i
  br label %loop
loop:
  %p = phi ptr addrspace(2) [ %start, %entry ], [ %next, %loop ]
  %v = load i8, ptr addrspace(2) %p
  %wide = zext i8 %v to i32
  %next = getelementptr i8, ptr addrspace(2) %p, i64 1
  br i1 %done, label %exit, label %loop
exit:
  %scaled = mul i32 %n, %wide
  store i32 %wide, ptr addrspace(1) %o
  %o1 = getelementptr i32, ptr addrspace(1) %o, i64 1
  store i32 %scaled, ptr addrspace(1) %o1
  ret void
}}
"#));
        let walks = selected_walks(&m, [last, 23]);
        assert_eq!(walks.len(), 1);
        let (select, phi) = walks[0];
        let start = def(&m, &phi.operands[0]);
        assert_eq!(start.class.opcode, Op::IAdd);
        assert_eq!(def(&m, &start.operands[1]).class.opcode, Op::UConvert);
        let offset = def(&m, &start.operands[0]);
        if last == 23 {
            assert_eq!(offset.operands, [Operand::LiteralBit64(3)]);
        } else {
            assert_eq!(offset.class.opcode, Op::Select);
            assert_eq!(offset.operands[0], table_selector(&m, select).operands[0]);
            assert_eq!(def(&m, &offset.operands[1]).operands, [Operand::LiteralBit64(11)]);
            assert_eq!(def(&m, &offset.operands[2]).operands, [Operand::LiteralBit64(3)]);
        }
        assert_eq!(walk_step(&m, phi).operands, [Operand::LiteralBit64(1)]);
        let [sum, scaled] = output_values(&m);
        assert_selected_input(&m, &sum.operands[0], select);
        assert_eq!(scaled.class.opcode, Op::IMul);
        assert_selected_input(&m, &scaled.operands[1], select);
    }
}

#[test]
fn q06_phi_reuses_the_number_of_the_selected_table() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk06.ll"));
    let walks = selected_walks(&m, [14, 8, 11]);
    assert_eq!(walks.len(), 1);
    let (select, index) = walks[0];
    let mut pending = vec![table_selector(&m, select)];
    let mut numbers = Vec::new();
    let mut nested = false;
    while let Some(id) = pending.pop() {
        match id.class.opcode {
            Op::Phi => pending.extend(id.operands.iter().step_by(2).map(|v| def(&m, v))),
            Op::Select => {
                assert_eq!(def(&m, &id.operands[1]).operands, [Operand::LiteralBit32(0)]); // UC
                assert_eq!(def(&m, &id.operands[2]).operands, [Operand::LiteralBit32(1)]); // UB
                nested = true;
            }
            Op::Constant => {
                let Operand::LiteralBit32(n) = id.operands[0] else { panic!("expected a table number") };
                numbers.push(n);
            }
            _ => panic!("unexpected table selector {id:?}"),
        }
    }
    assert!(nested && numbers.contains(&1) && numbers.contains(&2)); // direct UB and UA
    let load = def(&m, &select.operands[1]);
    let chain = def(&m, &load.operands[0]);
    let bound = def(&m, &chain.operands[1]);
    assert_eq!(def(&m, &bound.operands[2]).operands, [Operand::LiteralBit64(14)]); // UC
    assert_eq!(def(&m, &index.operands[0]).class.opcode, Op::UConvert);
    assert_eq!(walk_step(&m, index).operands, [Operand::LiteralBit64(1)]);
    let [sum, weighted] = output_values(&m);
    assert_selected_input(&m, &sum.operands[0], select);
    assert_selected_input(&m, &def(&m, &weighted.operands[0]).operands[0], select);
}

#[test]
fn nested_table_selects_stop_at_eight_distinct_tables() {
    let kernel = |n| {
        let mut ll = String::new();
        for i in 0..n {
            ll.push_str(&format!("@t{i} = internal addrspace(2) constant [4 x i32] zeroinitializer\n"));
        }
        ll.push_str("define i32 @main(i32 %x) {\nentry:\n");
        let mut base = "@t0".to_string();
        for i in 1..n {
            ll.push_str(&format!("  %c{i} = icmp eq i32 %x, {i}\n  %p{i} = select i1 %c{i}, ptr addrspace(2) @t{i}, ptr addrspace(2) {base}\n"));
            base = format!("%p{i}");
        }
        ll.push_str(&format!("  %v = load i32, ptr addrspace(2) {base}\n  ret i32 %v\n}}\n"));
        ll
    };
    assert_eq!(count(&emit(&kernel(8)), Op::Load), 8);
    let error = emit_vulkan_spirv(&kernel(9)).expect_err("ninth distinct table");
    assert!(error.contains("more than 8 constant tables"), "{error}");
}

#[test]
fn q08_inlined_halfword_walk_starts_at_zero() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk08.ll"));
    let walks = selected_walks(&m, [12, 6, 9]);
    assert_eq!(walks.len(), 1);
    let (select, index) = walks[0];
    assert_eq!(def(&m, &index.operands[0]).operands, [Operand::LiteralBit64(0)]);
    assert_eq!(walk_step(&m, index).operands, [Operand::LiteralBit64(2)]);
    let [sum, xor] = output_values(&m);
    let acc = def(&m, &sum.operands[0]);
    assert_selected_input(&m, &def(&m, &acc.operands[0]).operands[1], select);
    assert_selected_input(&m, &def(&m, &xor.operands[0]).operands[1], select);
}

#[test]
fn q11_byte_and_float_walks_use_separate_steps() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk11.ll"));
    let bytes = selected_walks(&m, [7, 10, 13]);
    let floats = selected_walks(&m, [9, 6]);
    assert_eq!((bytes.len(), floats.len()), (1, 1));
    let (byte, i) = bytes[0];
    let (float, j) = floats[0];
    assert_eq!(walk_step(&m, i).operands, [Operand::LiteralBit64(2)]);
    assert_eq!(walk_step(&m, j).operands, [Operand::LiteralBit64(1)]);
    let [sum, weighted] = output_values(&m);
    let product = def(&m, &sum.operands[0]);
    assert_selected_input(&m, &product.operands[1], byte);
    let convert = def(&m, &product.operands[0]);
    assert_selected_input(&m, &def(&m, float_to_uint_input(&m, convert)).operands[0], float);
    assert_selected_input(&m, &def(&m, &weighted.operands[0]).operands[1], byte);
    assert_eq!(def(&m, &weighted.operands[1]).operands[0], product.operands[0]);
}

#[test]
fn q12_struct_members_feed_their_respective_outputs() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk12.ll"));
    let [key, weight, flag, pad] = struct_walk(&m, [4, 9, 7]);
    let [sum, weighted] = output_values(&m);
    assert_selected_input(&m, &def(&m, &sum.operands[0]).operands[0], key);
    assert_selected_input(&m, &sum.operands[1], weight);
    let acc = def(&m, &weighted.operands[1]);
    assert_selected_input(&m, &def(&m, &acc.operands[1]).operands[1], flag);
    assert_selected_input(&m, &def(&m, &acc.operands[0]).operands[1], pad);
}

#[test]
fn q13_walks_backwards_in_the_chosen_word_table() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk13.ll"));
    let walks = selected_walks(&m, [14, 8, 11]);
    assert_eq!(walks.len(), 1);
    let (select, index) = walks[0];
    let delta = walk_step(&m, index);
    assert_eq!(delta.class.opcode, Op::Select);
    assert_eq!(def(&m, &delta.operands[1]).operands, [Operand::LiteralBit64(u64::MAX)]);
    assert_eq!(def(&m, &delta.operands[2]).operands, [Operand::LiteralBit64(0)]);
    let [sum, xor] = output_values(&m);
    assert_selected_input(&m, &def(&m, &sum.operands[0]).operands[0], select);
    assert_selected_input(&m, &xor.operands[0], select);
}

#[test]
fn q14_inlined_float_walk_scales_the_selected_value() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk14.ll"));
    let walks = selected_walks(&m, [11, 9, 6]);
    assert_eq!(walks.len(), 1);
    let (select, index) = walks[0];
    assert_eq!(walk_step(&m, index).operands, [Operand::LiteralBit64(2)]);
    let [sum, weighted] = output_values(&m);
    let product = def(&m, &sum.operands[0]);
    let convert = def(&m, &product.operands[0]);
    assert_selected_input(&m, &def(&m, float_to_uint_input(&m, convert)).operands[0], select);
    let xor = def(&m, &weighted.operands[0]);
    assert_eq!(def(&m, &xor.operands[0]).operands[0], product.operands[0]);
}

#[test]
fn q15_compares_indices_in_the_same_selected_table() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk15.ll"));
    let walks = selected_walks(&m, [10, 13, 7]);
    assert_eq!(walks.len(), 1);
    let (select, index) = walks[0];
    assert_eq!(walk_step(&m, index).operands, [Operand::LiteralBit64(1)]);
    let cmp = m.all_inst_iter().find(|i| i.class.opcode == Op::IEqual && i.operands[0] == index.operands[2])
        .expect("compare next index to end");
    let end = def(&m, &cmp.operands[1]);
    assert_eq!(end.class.opcode, Op::UConvert);
    assert_eq!(def(&m, &end.operands[0]).class.opcode, Op::Phi);
    let [hash, xor] = output_values(&m);
    assert_selected_input(&m, &hash.operands[1], select);
    assert_selected_input(&m, &def(&m, &xor.operands[1]).operands[1], select);
}

#[test]
fn q16_keeps_word_and_struct_walks_independent() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/walk16.ll"));
    let words = selected_walks(&m, [8, 14, 11]);
    assert_eq!(words.len(), 1);
    let (word, index) = words[0];
    assert_eq!(table_selector(&m, word).class.opcode, Op::Phi);
    assert_eq!(walk_step(&m, index).operands, [Operand::LiteralBit64(2)]);
    let [key, weight, flag] = struct_walk(&m, [7, 4]);
    let number = table_selector(&m, key);
    assert_eq!(number.class.opcode, Op::Select);
    assert_eq!(def(&m, &number.operands[1]).operands, [Operand::LiteralBit32(0)]);
    assert_eq!(def(&m, &number.operands[2]).operands, [Operand::LiteralBit32(1)]);
    let [sum, xor] = output_values(&m);
    let add = def(&m, &sum.operands[0]);
    assert_selected_input(&m, &def(&m, &add.operands[0]).operands[0], word);
    assert_selected_input(&m, &add.operands[1], key);
    assert_selected_input(&m, &def(&m, &xor.operands[0]).operands[0], word);
    let pair = def(&m, &xor.operands[1]);
    assert_selected_input(&m, &pair.operands[0], flag);
    assert_selected_input(&m, &pair.operands[1], weight);
}

#[test]
fn q15_walks_backwards_and_passes_the_original_index_to_the_helper() {
    let m = emit(r#"
@a = internal addrspace(2) constant [16 x i32] zeroinitializer
@b = internal addrspace(2) constant [16 x i32] zeroinitializer
define void @main(i1 %x, i64 %i, ptr addrspace(1) %o, i1 %done) {
entry:
  %base = select i1 %x, ptr addrspace(2) @a, ptr addrspace(2) @b
  %start = getelementptr i32, ptr addrspace(2) %base, i64 %i
  %end = getelementptr i32, ptr addrspace(2) %start, i64 5
  br label %loop
loop:
  %p = phi ptr addrspace(2) [ %end, %entry ], [ %prev, %loop ]
  %q = phi ptr addrspace(2) [ %start, %entry ], [ %next, %loop ]
  %v = load i32, ptr addrspace(2) %p
  %w = load i32, ptr addrspace(2) %q
  %step = select i1 %done, i64 0, i64 -1
  %prev = getelementptr i32, ptr addrspace(2) %p, i64 %step
  %next = getelementptr i32, ptr addrspace(2) %q, i64 1
  br i1 %done, label %exit, label %loop
exit:
  %sum = add i32 1, %w
  %helper = add i32 %v, %sum
  %mul = mul i32 3, %v
  %acc = add i32 %mul, %w
  %weighted = xor i32 %w, %acc
  store i32 %helper, ptr addrspace(1) %o
  %o1 = getelementptr i32, ptr addrspace(1) %o, i64 1
  store i32 %weighted, ptr addrspace(1) %o1
  ret void
}
"#);
    let walks = selected_walks(&m, [15, 15]);
    assert_eq!(walks.len(), 2);
    let ((back_load, reverse), (next_load, forward)) = if walk_step(&m, walks[0].1).class.opcode == Op::Select {
        (walks[0], walks[1])
    } else {
        (walks[1], walks[0])
    };
    assert_eq!(table_selector(&m, back_load).result_id, table_selector(&m, next_load).result_id);
    let end = def(&m, &reverse.operands[0]);
    assert_eq!(end.class.opcode, Op::IAdd);
    assert_eq!(end.operands[0], forward.operands[0]);
    assert_eq!(def(&m, &end.operands[1]).operands, [Operand::LiteralBit64(5)]);
    let delta = walk_step(&m, reverse);
    assert_eq!(delta.class.opcode, Op::Select);
    assert_eq!(def(&m, &delta.operands[1]).operands, [Operand::LiteralBit64(0)]);
    assert_eq!(def(&m, &delta.operands[2]).operands, [Operand::LiteralBit64(u64::MAX)]);
    assert_eq!(walk_step(&m, forward).operands, [Operand::LiteralBit64(1)]);
    let [helper, weighted] = output_values(&m);
    assert_eq!(helper.class.opcode, Op::IAdd);
    let sum = def(&m, &helper.operands[1]);
    assert_selected_input(&m, &sum.operands[1], next_load);
    let acc = def(&m, &weighted.operands[1]);
    assert_selected_input(&m, &def(&m, &acc.operands[0]).operands[1], back_load);
}

#[test]
fn a_table_walk_refuses_incompatible_or_nonconstant_arms() {
    let ll = r#"
@a = internal addrspace(2) constant [4 x i32] zeroinitializer
@b = internal addrspace(2) constant [4 x i16] zeroinitializer
define i32 @main(i1 %x, i1 %done, ptr addrspace(2) %buffer) {
entry:
  %base = select i1 %x, ptr addrspace(2) @a, ptr addrspace(2) @b
  br label %loop
loop:
  %p = phi ptr addrspace(2) [ %base, %entry ], [ %next, %loop ]
  %v = load i32, ptr addrspace(2) %p
  %next = getelementptr i32, ptr addrspace(2) %p, i64 1
  br i1 %done, label %exit, label %loop
exit:
  ret i32 %v
}
"#;
    emit_vulkan_spirv(ll).expect_err("different element widths");
    emit_vulkan_spirv(&ll.replace("constant [4 x i16]", "global [4 x i32]")).expect_err("mutable array");
    emit_vulkan_spirv(&ll.replace("ptr addrspace(2) @b", "ptr addrspace(2) %buffer")).expect_err("buffer arm");
}

#[test]
fn a_member_cursor_keeps_its_field_and_index_across_both_merges() {
    let ll = r#"
%Tables = type { [8 x i16], [8 x i16] }
@tab = internal addrspace(2) constant %Tables zeroinitializer
define i64 @main(i64 %i, i1 %move, i1 %done) {
entry:
  %start = getelementptr %Tables, ptr addrspace(2) @tab, i64 0, i32 1, i64 %i
  br label %loop
loop:
  %p = phi ptr addrspace(2) [ %start, %entry ], [ %next, %join ]
  %v = load i16, ptr addrspace(2) %p
  br i1 %move, label %step, label %join
step:
  %back = getelementptr i16, ptr addrspace(2) %p, i64 -1
  br label %join
join:
  %next = phi ptr addrspace(2) [ %p, %loop ], [ %back, %step ]
  br i1 %done, label %exit, label %loop
exit:
  %n = ptrtoint ptr addrspace(2) %next to i64
  %d = sub i64 %n, ptrtoint (ptr addrspace(2) getelementptr inbounds (%Tables, ptr addrspace(2) @tab, i64 0, i32 1, i64 0) to i64)
  %wide = zext i16 %v to i64
  %r = add i64 %wide, %d
  ret i64 %r
}
"#;
    let m = emit(ll);
    assert_no_pointer_phis(&m);
    let load = m.all_inst_iter().find(|i| i.class.opcode == Op::Load).unwrap();
    let chain = def(&m, &load.operands[0]);
    assert_eq!(chain.class.opcode, Op::InBoundsAccessChain);
    let root = def(&m, &chain.operands[0]);
    assert_eq!(root.class.opcode, Op::Variable);
    assert_eq!(root.operands[0], Operand::StorageClass(StorageClass::Private));
    assert_eq!(def(&m, &chain.operands[1]).operands, [Operand::LiteralBit32(1)]);
    let bound = def(&m, &chain.operands[2]);
    let header = def(&m, &bound.operands[1]);
    assert_eq!(header.class.opcode, Op::Phi);
    let join = def(&m, &header.operands[2]);
    assert_eq!(join.class.opcode, Op::Phi);
    assert_eq!(def(&m, &join.operands[0]).result_id, header.result_id);
    let step = def(&m, &join.operands[2]);
    assert_eq!(step.class.opcode, Op::IAdd);
    assert_eq!(step.operands[0], join.operands[0]);
    assert_eq!(def(&m, &step.operands[1]).operands, [Operand::LiteralBit64(u64::MAX)]);
    let bytes = m.all_inst_iter().find(|i| i.class.opcode == Op::IMul).unwrap();
    assert_eq!(def(&m, &bytes.operands[0]).result_id, join.result_id);
    assert_eq!(def(&m, &bytes.operands[1]).operands, [Operand::LiteralBit64(2)]);

    let other = ll.replace("i16, ptr addrspace(2) %p, i64 -1", "%Tables, ptr addrspace(2) @tab, i64 0, i32 0, i64 %i");
    emit_vulkan_spirv(&other).expect_err("the backedge changes field");
}

#[test]
fn a_byte_cursor_indexes_packed_rows_before_extracting_a_byte() {
    let m = emit(r#"
%Tables = type { [4 x i16], [4 x [3 x float]] }
@tab = internal addrspace(2) constant %Tables zeroinitializer
define i32 @main(i64 %i, i1 %done) {
entry:
  %start = getelementptr i8, ptr addrspace(2) getelementptr inbounds (%Tables, ptr addrspace(2) @tab, i64 0, i32 1, i64 0), i64 %i
  br label %loop
loop:
  %p = phi ptr addrspace(2) [ %start, %entry ], [ %next, %loop ]
  %v = load i8, ptr addrspace(2) %p
  %next = getelementptr i8, ptr addrspace(2) %p, i64 -5
  br i1 %done, label %exit, label %loop
exit:
  %n = ptrtoint ptr addrspace(2) %p to i64
  %lo = trunc i64 %n to i32
  %d = sub i32 %lo, ptrtoint (ptr addrspace(2) getelementptr inbounds (%Tables, ptr addrspace(2) @tab, i64 0, i32 1, i64 0) to i32)
  %wide = zext i8 %v to i32
  %r = add i32 %wide, %d
  ret i32 %r
}
"#);
    assert_no_pointer_phis(&m);
    let extract = m.all_inst_iter().find(|i| i.class.opcode == Op::VectorExtractDynamic).unwrap();
    let byte = def(&m, &extract.operands[1]);
    assert_eq!(byte.class.opcode, Op::UMod);
    assert_eq!(def(&m, &byte.operands[1]).operands, [Operand::LiteralBit64(4)]);
    assert_eq!(def(&m, &byte.operands[0]).class.opcode, Op::Phi);
    let bits = def(&m, &extract.operands[0]);
    let load = def(&m, &bits.operands[0]);
    let chain = def(&m, &load.operands[0]);
    assert_eq!(chain.class.opcode, Op::InBoundsAccessChain);
    assert_eq!(def(&m, &chain.operands[0]).operands[0], Operand::StorageClass(StorageClass::Private));
    assert_eq!(def(&m, &chain.operands[1]).operands, [Operand::LiteralBit32(1)]);
    for (slot, op) in [(2, Op::UDiv), (3, Op::UMod)] {
        let bound = def(&m, &chain.operands[slot]);
        let part = def(&m, &bound.operands[1]);
        assert_eq!(part.class.opcode, op);
        assert_eq!(def(&m, &part.operands[1]).operands, [Operand::LiteralBit64(3)]);
        let scalar = def(&m, &part.operands[0]);
        assert_eq!(scalar.class.opcode, Op::UDiv);
        assert_eq!(scalar.operands, byte.operands);
    }
    assert!(m.all_inst_iter().any(|i| i.class.opcode == Op::UConvert && i.operands[0] == byte.operands[0]));
}

#[test]
fn ct05_stores_both_selected_loads() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/ct05.ll"));
    assert_eq!(count(&m, Op::Load), 5); // c and two pairs of table reads
    assert_eq!(count(&m, Op::Store), 2);
    for store in m.all_inst_iter().filter(|i| i.class.opcode == Op::Store) {
        let mut value = def(&m, &store.operands[1]);
        if value.class.opcode == Op::CopyObject {
            value = def(&m, &value.operands[0]);
        }
        assert_eq!(value.class.opcode, Op::Select);
        let roots = [1, 2].map(|arm| {
            let load = def(&m, &value.operands[arm]);
            assert_eq!(load.class.opcode, Op::Load);
            let chain = def(&m, &load.operands[0]);
            assert_eq!(chain.class.opcode, Op::InBoundsAccessChain);
            let root = def(&m, &chain.operands[0]);
            assert_eq!(root.operands[0], Operand::StorageClass(StorageClass::Private));
            root.result_id
        });
        assert_ne!(roots[0], roots[1]);
    }
}

#[test]
fn nested_table_reads_bound_each_arm_after_arithmetic() {
    let m = emit(r#"
@a = internal addrspace(2) constant [2 x i16] [i16 7, i16 11]
@b = internal addrspace(2) constant [3 x i16] [i16 9, i16 3, i16 13]
@c = internal addrspace(2) constant [5 x i16] zeroinitializer
define i16 @main(i1 %x, i1 %y, i64 %i) {
entry:
  %ab = select i1 %x, ptr addrspace(2) @a, ptr addrspace(2) @b
  %p = select i1 %y, ptr addrspace(2) %ab, ptr addrspace(2) @c
  %q = getelementptr i16, ptr addrspace(2) %p, i64 %i
  %v = load i16, ptr addrspace(2) %q
  ret i16 %v
}
"#);
    assert_eq!(count(&m, Op::Load), 3);
    assert_eq!(count(&m, Op::Select), 7); // two table numbers, three bounds and two value selects
    let mut limits = Vec::new();
    for load in m.all_inst_iter().filter(|i| i.class.opcode == Op::Load) {
        let chain = def(&m, &load.operands[0]);
        let index = def(&m, &chain.operands[1]);
        assert_eq!(index.class.opcode, Op::Select);
        let check = def(&m, &index.operands[0]);
        assert_eq!(check.class.opcode, Op::ULessThan);
        assert_eq!(check.operands.as_slice(), &index.operands[1..]);
        let last = def(&m, &index.operands[2]);
        let Operand::LiteralBit64(n) = last.operands[0] else { panic!("expected upper bound") };
        limits.push(n);
    }
    limits.sort_unstable();
    assert_eq!(limits, [1, 2, 4]);
}

#[test]
fn same_table_select_needs_one_load() {
    let m = emit(r#"
@a = internal addrspace(2) constant [3 x i32] [i32 3, i32 7, i32 11]
define i32 @main(i1 %x, i64 %i) {
entry:
  %q = getelementptr [3 x i32], ptr addrspace(2) @a, i64 0, i64 %i
  %p = select i1 %x, ptr addrspace(2) getelementptr ([3 x i32], ptr addrspace(2) @a, i64 0, i64 2), ptr addrspace(2) %q
  %v = load i32, ptr addrspace(2) %p
  ret i32 %v
}
"#);
    assert_eq!(count(&m, Op::Load), 1);
    let load = m.all_inst_iter().find(|i| i.class.opcode == Op::Load).unwrap();
    let chain = def(&m, &load.operands[0]);
    let bound = def(&m, &chain.operands[1]);
    assert_eq!(bound.class.opcode, Op::Select);
    assert_eq!(def(&m, &bound.operands[1]).class.opcode, Op::Select);
}

#[test]
fn phi_of_struct_tables_preserves_the_predecessor_index_and_member() {
    let m = emit(r#"
%E = type { i32, [2 x i8] }
@a = internal addrspace(2) constant [3 x %E] zeroinitializer
@b = internal addrspace(2) constant [2 x %E] zeroinitializer
define i8 @main(i1 %x, i64 %i) {
entry:
  br i1 %x, label %left, label %right
left:
  %j = add i64 %i, 1
  %q = getelementptr [3 x %E], ptr addrspace(2) @a, i64 0, i64 %j
  br label %join
right:
  br label %join
join:
  %p = phi ptr addrspace(2) [ %q, %left ], [ @b, %right ]
  %f = getelementptr %E, ptr addrspace(2) %p, i64 0, i32 1, i64 %i
  %v = load i8, ptr addrspace(2) %f
  ret i8 %v
}
"#);
    assert_eq!(count(&m, Op::Load), 2);
    for load in m.all_inst_iter().filter(|i| i.class.opcode == Op::Load) {
        let chain = def(&m, &load.operands[0]);
        let bound = def(&m, &chain.operands[1]);
        assert_eq!(def(&m, &bound.operands[1]).class.opcode, Op::Phi);
        assert_eq!(def(&m, &chain.operands[2]).operands, [Operand::LiteralBit32(1)]);
        assert_eq!(def(&m, &chain.operands[3]).class.opcode, Op::Select);
    }
}

#[test]
fn pointer_difference_in_one_table_is_the_index_times_the_element_size() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/ct09.ll"));
    let product = m.all_inst_iter().find(|i| i.class.opcode == Op::IMul).expect("index times size");
    assert_eq!(def(&m, &product.operands[0]).class.opcode, Op::Phi);
    assert_eq!(def(&m, &product.operands[1]).operands, [Operand::LiteralBit64(4)]);
}

fn difference(table: &str, rest: &str) -> String {
    format!(
        r#"
@a = internal addrspace(2) constant [3 x i32] [i32 3, i32 7, i32 11]
@b = internal addrspace(2) constant [3 x i32] [i32 1, i32 2, i32 4]
define i64 @main(i1 %x, i64 %i) {{
entry:
  %q = getelementptr i32, ptr addrspace(2) @a, i64 %i
  %p = select i1 %x, ptr addrspace(2) @{table}, ptr addrspace(2) %q
  %n = ptrtoint ptr addrspace(2) %p to i64
{rest}
}}
"#
    )
}

#[test]
fn table_addresses_are_refused_except_in_a_difference_within_the_table() {
    let sub = "  %d = sub i64 %n, ptrtoint (ptr addrspace(2) @a to i64)\n  ret i64 %d";
    emit(&difference("a", sub));
    // another table: no difference exists
    emit_vulkan_spirv(&difference("b", sub)).expect_err("two tables");
    let other = "  %d = sub i64 %n, ptrtoint (ptr addrspace(2) @b to i64)\n  ret i64 %d";
    emit_vulkan_spirv(&difference("a", other)).expect_err("difference from another table");
    let err = emit_vulkan_spirv(&difference("a", "  ret i64 %n")).expect_err("address as a value");
    assert!(err.contains("ptrtoint"), "{err}");
}

#[test]
fn store_through_a_chosen_table_is_refused() {
    let err = emit_vulkan_spirv(
        r#"
@a = internal addrspace(2) constant [2 x i32] [i32 3, i32 7]
@b = internal addrspace(2) constant [2 x i32] [i32 1, i32 2]
define void @main(i1 %x, i1 %y) {
entry:
  %ab = select i1 %x, ptr addrspace(2) @a, ptr addrspace(2) @b
  %p = select i1 %y, ptr addrspace(2) %ab, ptr addrspace(2) @a
  store i32 0, ptr addrspace(2) %p
  ret void
}
"#,
    );
    assert!(err.is_err(), "{err:?}");
}

/// The roots of the two phis came out in the other order on every round of the slot analysis, which never ended.
#[test]
fn phis_that_feed_each_other_from_two_tables_terminate() {
    let _ = emit_vulkan_spirv(
        r#"
@a = internal addrspace(2) constant [8 x i32] zeroinitializer
@c = internal addrspace(2) constant [16 x i32] zeroinitializer
define i32 @main(i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %next, %loop ]
  %p = phi ptr addrspace(2) [ @a, %entry ], [ %np, %loop ]
  %q = phi ptr addrspace(2) [ @c, %entry ], [ %nq, %loop ]
  %np = getelementptr i32, ptr addrspace(2) %q, i64 1
  %nq = getelementptr i32, ptr addrspace(2) %p, i64 2
  %next = add i32 %i, 1
  %done = icmp eq i32 %next, %n
  br i1 %done, label %exit, label %loop
exit:
  %v = load i32, ptr addrspace(2) %p
  ret i32 %v
}
"#,
    );
}

#[test]
fn table_address_does_not_survive_a_round_trip_as_a_wrong_value() {
    let round = "  %r = inttoptr i64 %n to ptr addrspace(2)\n  %v = load i32, ptr addrspace(2) %r\n  %w = zext i32 %v to i64\n  ret i64 %w";
    let err = emit_vulkan_spirv(&difference("a", round));
    assert!(err.is_err(), "a load through the address of a table returned a value");
}

#[test]
fn compare_with_the_end_of_a_table_compares_indices() {
    let m = emit(r#"
@a = internal addrspace(2) constant [8 x i32] zeroinitializer
define i1 @main(i64 %i) {
entry:
  %p = getelementptr inbounds [8 x i32], ptr addrspace(2) @a, i64 0, i64 %i
  %c = icmp ult ptr addrspace(2) %p, getelementptr inbounds ([8 x i32], ptr addrspace(2) @a, i64 1, i64 0)
  ret i1 %c
}
"#);
    let less = m.all_inst_iter().find(|i| i.class.opcode == Op::SLessThan).expect("index compare");
    let end = def(&m, &less.operands[1]);
    assert_eq!(end.operands, [Operand::LiteralBit64(8)]);
}

fn table_array(extra: &str) -> String {
    format!(
        r#"
@a = internal addrspace(2) constant [2 x i32] [i32 3, i32 7]
@b = internal addrspace(2) constant [2 x i32] [i32 1, i32 2]
define i32 @main(i64 %i, i1 %x) {{
entry:
  %t = alloca [2 x ptr addrspace(2)]
  %s0 = getelementptr [2 x ptr addrspace(2)], ptr %t, i64 0, i64 0
  store ptr addrspace(2) @a, ptr %s0
  %s1 = getelementptr [2 x ptr addrspace(2)], ptr %t, i64 0, i64 1
  store ptr addrspace(2) @b, ptr %s1
{extra}
  %s = getelementptr [2 x ptr addrspace(2)], ptr %t, i64 0, i64 %i
  %p = load ptr addrspace(2), ptr %s
  %v = load i32, ptr addrspace(2) %p
  ret i32 %v
}}
"#
    )
}

#[test]
fn local_array_of_tables_reads_the_table_the_index_names() {
    let m = emit(&table_array(""));
    assert_eq!(count(&m, Op::IEqual), 2); // slot index, then table number
    assert_eq!(count(&m, Op::Load), 2);
}

#[test]
fn local_array_of_tables_that_is_written_twice_is_not_taken_as_fixed() {
    let ll = table_array("  br i1 %x, label %w, label %r\nw:\n  store ptr addrspace(2) @a, ptr %s1\n  br label %r\nr:");
    emit_vulkan_spirv(&ll).expect_err("the slot changes at run time");
}

#[test]
fn helpers_step_from_the_supplied_vector_table_element() {
    for (ll, offsets) in [
        (include_str!("../../../tests/fixtures/constant-tables/half_table12.ll"), [0, 8, 4]),
        (include_str!("../../../tests/fixtures/constant-tables/char_table14.ll"), [0, 8, 0]),
    ] {
        let m = emit(ll);
        for f in &m.functions { for i in f.all_inst_iter() { eprintln!("I {:?} {:?} {:?} {:?}", i.class.opcode, i.result_type, i.result_id, i.operands); } }
        for i in &m.types_global_values { eprintln!("G {:?} {:?} {:?}", i.class.opcode, i.result_id, i.operands); }
        let mut actual = Vec::new();
        for load in m.all_inst_iter().filter(|i| i.class.opcode == Op::Load) {
            let chain = def(&m, &load.operands[0]);
            if super::pointer_type_storage_class(&m, chain.result_type.unwrap()) != Some(StorageClass::Private) {
                continue;
            }
            let [table, index] = chain.operands.as_slice() else { panic!("{chain:?}") };
            assert_eq!(def(&m, table).class.opcode, Op::Variable);
            let index = def(&m, index);
            let step = if index.class.opcode == Op::IAdd {
                let [Operand::LiteralBit64(n)] = def(&m, &index.operands[0]).operands.as_slice()
                    else { panic!("{index:?}") };
                actual.push(*n);
                def(&m, &index.operands[1])
            } else {
                actual.push(0);
                index
            };
            assert_eq!(step.class.opcode, Op::UConvert);
            assert_eq!(def(&m, &step.operands[0]).class.opcode, Op::BitwiseAnd);
        }
        assert_eq!(actual, offsets);
        let [first, second] = output_values(&m);
        assert_ne!(first.result_id, second.result_id);
    }
}

#[test]
fn stepping_a_record_table_keeps_member_and_lane_indices() {
    let m = emit(r#"
%R = type { <2 x i32>, i32 }
@table = internal addrspace(2) constant [16 x %R] zeroinitializer
define void @k(ptr addrspace(1) %out, i64 %i) {
entry:
  %v = call fastcc i32 @read(ptr addrspace(2) getelementptr inbounds ([16 x %R], ptr addrspace(2) @table, i64 0, i64 8), i64 %i)
  store i32 %v, ptr addrspace(1) %out
  ret void
}
define internal fastcc i32 @read(ptr addrspace(2) %p, i64 %i) {
entry:
  %q = getelementptr inbounds %R, ptr addrspace(2) %p, i64 %i
  %record = load %R, ptr addrspace(2) %q
  %word = extractvalue %R %record, 1
  %lane = getelementptr inbounds %R, ptr addrspace(2) %p, i64 0, i32 0, i32 1
  %x = load i32, ptr addrspace(2) %lane
  %sum = add i32 %word, %x
  ret i32 %sum
}
"#);
    let mut loads = m.all_inst_iter().filter(|i| i.class.opcode == Op::Load);
    let record = def(&m, &loads.next().unwrap().operands[0]);
    let [table, index] = record.operands.as_slice() else { panic!("{record:?}") };
    assert_eq!(def(&m, table).class.opcode, Op::Variable);
    let sum = def(&m, index);
    assert_eq!(sum.class.opcode, Op::IAdd);
    assert_eq!(def(&m, &sum.operands[0]).operands, [Operand::LiteralBit64(8)]);
    assert_eq!(def(&m, &sum.operands[1]).result_id, m.functions[0].parameters[1].result_id);
    let lane = def(&m, &loads.next().unwrap().operands[0]);
    let (path, tail) = lane.operands.split_at(lane.operands.len() - 2);
    let path = if let [base] = path { def(&m, base).operands.as_slice() } else { path };
    assert_eq!(path, [table.clone(), sum.operands[0].clone()]);
    assert_eq!(def(&m, &tail[0]).operands, [Operand::LiteralBit32(0)]);
    assert_eq!(def(&m, &tail[1]).operands, [Operand::LiteralBit32(1)]);
}

#[test]
fn half_pairs_step_in_table_elements() {
    let m = emit(include_str!("../../../tests/fixtures/constant-tables/half_table12.ll"));
    let table = m.types_global_values.iter().find(|i| i.class.opcode == Op::Variable
        && super::pointer_type_storage_class(&m, i.result_type.unwrap()) == Some(StorageClass::Private)).unwrap();
    let array = def(&m, &def(&m, &Operand::IdRef(table.result_type.unwrap())).operands[1]);
    let vector = def(&m, &array.operands[0]);
    assert_eq!((array.class.opcode, vector.class.opcode), (Op::TypeArray, Op::TypeVector));
    assert_eq!(def(&m, &array.operands[1]).operands, [Operand::LiteralBit32(16)]);
    assert_eq!(vector.operands[1], Operand::LiteralBit32(2));
}

#[test]
fn char_triples_step_in_table_elements() {
    emit(include_str!("../../../tests/fixtures/constant-tables/char_table14.ll"));
}

#[test]
fn a_chosen_table_record_walks_its_member_array_after_the_helpers_are_inlined() {
    let ll = include_str!("../../../tests/fixtures/constant-tables/chosen_member_walk.ll");
    crate::translate_sanitized_native(ll, crate::passes::Stage::Kernel, std::path::Path::new("")).expect("translate");
}

#[test]
fn a_helper_given_two_places_of_one_buffer_is_inlined() {
    let ll = include_str!("../../../tests/fixtures/padding/two_offsets_helper.ll");
    crate::translate_sanitized_native(ll, crate::passes::Stage::Kernel, std::path::Path::new("")).expect("translate");
}

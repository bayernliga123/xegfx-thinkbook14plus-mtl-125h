//! Accesses to packed members and copies that run past an array inside a struct.
use super::*;
use crate::passes::Stage;
use crate::spirv_module::Instruction;
use spirv::MemoryAccess;
use std::collections::BTreeSet;

fn translate(ll: &str) -> Module {
    let spv = crate::translate_native_no_retry(ll, Stage::Kernel).expect("translate");
    load_bytes(&spv).expect("load spv")
}

fn translate_valid(ll: &str) -> Module {
    let spv = crate::translate_native_no_retry(ll, Stage::Kernel).expect("translate");
    let tmp = std::env::temp_dir().join(format!("m2v_packed_access_{}", std::process::id()));
    std::fs::create_dir_all(&tmp).unwrap();
    crate::tools::spirv_val_bytes(&spv, &tmp).expect("spirv-val");
    load_bytes(&spv).expect("load spv")
}

fn defs(m: &Module) -> HashMap<Word, &Instruction> {
    m.all_inst_iter().filter_map(|i| Some((i.result_id?, i))).collect()
}

fn id(op: &Operand) -> Word {
    match op {
        Operand::IdRef(id) => *id,
        other => panic!("not an id: {other:?}"),
    }
}

fn constant(defs: &HashMap<Word, &Instruction>, word: Word) -> Option<u32> {
    match (defs[&word].class.opcode, defs[&word].operands.first()) {
        (Op::Constant, Some(Operand::LiteralBit32(v))) => Some(*v),
        (Op::IAdd, _) => Some(constant(defs, id(&defs[&word].operands[0]))? + constant(defs, id(&defs[&word].operands[1]))?),
        _ => None,
    }
}

const BACKSTEP: &str = include_str!("../../../tests/fixtures/w0014.ll");

fn load_index<'a>(m: &Module, defs: &HashMap<Word, &'a Instruction>) -> &'a Instruction {
    let load = m.all_inst_iter().find(|i| i.class.opcode == Op::Load).unwrap();
    let chain = defs[&id(&load.operands[0])];
    assert!(matches!(chain.class.opcode, Op::AccessChain | Op::InBoundsAccessChain));
    defs[&id(chain.operands.last().unwrap())]
}

#[test]
fn backwards_step_wraps_before_word_division() {
    for (width, base) in [(32, 64), (16, 66), (8, 67)] {
        let ll = BACKSTEP.replace("i64 64", &format!("i64 {base}"));
        let ll = if width == 32 {
            ll
        } else {
            ll.replace("%r = load i32", &format!("%v = load i{width}"))
                .replace("%p, align 4", "%p, align 1")
                .replace("store i32", &format!("%r = zext i{width} %v to i32\n  store i32"))
        };
        let m = load_bytes(&super::super::emit_vulkan_spirv_all_buffers_raw(&ll).unwrap()).unwrap();
        let defs = defs(&m);
        let div = load_index(&m, &defs);
        assert_eq!(div.class.opcode, Op::UDiv);
        assert_eq!(constant(&defs, id(&div.operands[1])), Some(4));
        let add = defs[&id(&div.operands[0])];
        assert_eq!(add.class.opcode, Op::IAdd);
        assert_eq!(constant(&defs, id(&add.operands[0])), Some(base));
        let offset = defs[&id(&add.operands[1])];
        assert_eq!(offset.class.opcode, Op::UConvert);
        assert_eq!(defs[&id(&offset.operands[0])].class.opcode, Op::SConvert);
        if width != 32 {
            let lane = m.all_inst_iter().find(|i| i.class.opcode == Op::CompositeExtract).unwrap();
            assert_eq!(lane.operands[1], Operand::LiteralBit32((base % 4) * 8 / width));
        }
    }
}

#[test]
fn zext_step_keeps_split_word_index() {
    for (extension, op) in [("zext", Op::UConvert), ("sext", Op::SConvert)] {
        let ll = BACKSTEP.replace("sext i32 %neg", &format!("{extension} i32 %off"));
        let m = load_bytes(&super::super::emit_vulkan_spirv(&ll).unwrap()).unwrap();
        let defs = defs(&m);
        let add = load_index(&m, &defs);
        assert_eq!(add.class.opcode, Op::IAdd);
        assert_eq!(constant(&defs, id(&add.operands[0])), Some(16));
        let div = defs[&id(&add.operands[1])];
        assert_eq!(div.class.opcode, Op::UDiv);
        assert_eq!(constant(&defs, id(&div.operands[1])), Some(4));
        let offset = defs[&id(&div.operands[0])];
        assert_eq!(offset.class.opcode, Op::UConvert);
        assert_eq!(defs[&id(&offset.operands[0])].class.opcode, op);
    }
}

#[test]
fn literal_packed_gep_uses_byte_stride() {
    let packed = include_str!("../../../tests/fixtures/w0011.ll");
    let ordinary = packed.replace("<{ i8, i32, i16 }>", "{ i8, i32, i16 }");
    for (ll, expected) in [(packed, 22), (ordinary.as_str(), 40)] {
        let kern = crate::meta::parse_air_kernel_meta(ll);
        let emitted = crate::native::emit_vulkan_spirv_with_sidecar(
            ll, kern.as_ref(), Some("k"), kern.as_ref().map(|m| &m.buffer_layouts),
        ).unwrap();
        let offsets: Vec<_> = emitted.sidecar.buffer_access_offsets.iter()
            .map(|fact| fact.byte_offset).collect();
        assert_eq!(offsets, [expected]);
    }

    let m = load_bytes(&crate::native::emit_vulkan_spirv_all_buffers_raw(packed).unwrap()).unwrap();
    let defs = defs(&m);
    let div = load_index(&m, &defs);
    assert_eq!(div.class.opcode, Op::UDiv);
    assert_eq!(constant(&defs, id(&div.operands[0])), Some(22));
    assert_eq!(constant(&defs, id(&div.operands[1])), Some(4));
}

#[test]
fn dynamic_record_loads_low_half_and_last_byte() {
    // [3 x { i16, [2 x i8] }], thread 2: the i16 at 8 and the byte at 11
    let m = translate(include_str!("../../../tests/fixtures/w0013.ll"));
    assert_eq!(buffer_bytes(&m, Op::Load, 0, 2, 8..12), [8, 9, 11]);
}

/// (bit width of the value, `Aligned` operand) of every load (`Op::Load`) or store of a storage buffer.
fn buffer_accesses(m: &Module, op: Op) -> Vec<(u32, Option<u32>)> {
    let defs = defs(m);
    m.all_inst_iter()
        .filter(|i| i.class.opcode == op)
        .filter_map(|i| {
            let pointer = defs[&defs[&id(&i.operands[0])].result_type?];
            if pointer.operands[0] != Operand::StorageClass(StorageClass::StorageBuffer) {
                return None;
            }
            let value = defs[&id(&pointer.operands[1])];
            let Operand::LiteralBit32(width) = value.operands[0] else {
                return None;
            };
            let at = if op == Op::Load { 1 } else { 2 };
            let aligned = match (i.operands.get(at), i.operands.get(at + 1)) {
                (Some(Operand::MemoryAccess(f)), Some(Operand::LiteralBit32(a))) if f.contains(MemoryAccess::ALIGNED) => Some(*a),
                _ => None,
            };
            Some((width, aligned))
        })
        .collect()
}

#[test]
fn packed_members_are_not_taken_to_be_naturally_aligned() {
    // not validated here: a packed block needs scalarBlockLayout, which spirv_val_bytes does not allow
    let m = translate(include_str!("../../../tests/fixtures/pointers/e-packed-odd.ll"));
    // <{ i8, i16, i64, i8 }>: 12 bytes, the i16 at offset 1 and the i64 at offset 3, so both can start at any odd address
    let wide: Vec<_> = buffer_accesses(&m, Op::Load).into_iter().filter(|a| a.0 > 8).collect();
    assert_eq!(wide, [(16, Some(1)), (64, Some(1))]);
    assert_eq!(buffer_accesses(&m, Op::Store), [(32, Some(4)); 3]);
    // sizeof is 12, not rounded up to the alignment of the i64
    let mut strides: Vec<_> = m.annotations.iter()
        .filter(|i| i.operands.get(1) == Some(&Operand::Decoration(spirv::Decoration::ArrayStride)))
        .map(|i| i.operands[2].clone()).collect();
    strides.sort_by_key(|s| format!("{s:?}"));
    assert_eq!(strides, [Operand::LiteralBit32(12), Operand::LiteralBit32(4)]);
}

#[test]
fn packed_member_store_names_its_real_alignment() {
    // the i32 at offset 1 of a 5 byte struct can start at any address; not validated, as above
    let m = translate(
        r#"
%struct.P = type <{ i8, i32 }>

define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %o, i32 noundef %i) {
entry:
  %idx = zext i32 %i to i64
  %p = getelementptr inbounds %struct.P, ptr addrspace(1) %o, i64 %idx, i32 1
  store i32 %i, ptr addrspace(1) %p, align 1
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.struct_type_info", !5, !"air.arg_type_size", i32 5, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"P", !"air.arg_name", !"o"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!5 = !{i32 0, i32 1, i32 0, !"uchar", !"a", i32 1, i32 4, i32 0, !"uint", !"b"}
"#,
    );
    assert_eq!(buffer_accesses(&m, Op::Store), [(32, Some(1))]);
}

#[test]
fn the_low_bytes_of_the_first_member_of_a_constant_record() {
    // `*(constant uchar *)s` where s points to { half; uint }: every load narrower than the first member
    for (member, name, size, load, convert) in [
        ("half", "half", 2, "i8", "zext i8 %v to i32"),
        ("float", "float", 4, "i16", "zext i16 %v to i32"),
        ("i32", "uint", 4, "half", "fptoui half %v to i32"),
    ] {
        let m = translate_valid(&format!(
            r#"
%struct.A = type {{ {member}, i32 }}

define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %o, ptr addrspace(2) noundef "air-buffer-no-alias" %s) {{
entry:
  %v = load {load}, ptr addrspace(2) %s, align 1
  %r = {convert}
  store i32 %r, ptr addrspace(1) %o, align 4
  ret void
}}

!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !5, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"A", !"air.arg_name", !"s"}}
!5 = !{{i32 0, i32 {size}, i32 0, !"{name}", !"h", i32 4, i32 4, i32 0, !"uint", !"u"}}
"#
        ));
        let defs = defs(&m);
        let low = m.all_inst_iter().find(|i| i.class.opcode == Op::UConvert && {
            let from = defs[&id(&i.operands[0])];
            let from = if from.class.opcode == Op::Bitcast { defs[&id(&from.operands[0])] } else { from };
            from.class.opcode == Op::Load
        });
        assert!(low.is_some(), "{load} of {member}: no low bytes of the loaded member");
    }
}

/// The variable a pointer is based on, and the member path below the last index that is not a constant.
fn place(m: &Module, defs: &HashMap<Word, &Instruction>, mut ptr: Word) -> (String, Vec<u32>) {
    let mut indices = Vec::new();
    while matches!(defs[&ptr].class.opcode, Op::AccessChain | Op::InBoundsAccessChain) {
        let chain = defs[&ptr];
        indices.splice(0..0, chain.operands[1..].iter().map(|op| constant(defs, id(op))));
        ptr = id(&chain.operands[0]);
    }
    let binding = m.annotations.iter().find_map(|a| match a.operands.as_slice() {
        [Operand::IdRef(t), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(b)] if *t == ptr => Some(*b),
        _ => None,
    });
    let name = match (binding, &defs[&ptr].operands[0]) {
        (Some(b), _) => format!("buffer{b}"),
        (None, Operand::StorageClass(class)) => format!("{class:?}"),
        other => panic!("not a variable: {other:?}"),
    };
    let start = indices.iter().rposition(Option::is_none).map_or(0, |i| i + 1);
    (name, indices[start..].iter().map(|i| i.unwrap()).collect())
}

#[test]
fn a_helper_that_gets_a_threadgroup_array_writes_the_named_member() {
    // member 0 is an array of float2, so an index too many ([0][0][2][2]) still named a float: a silent wrong place
    for element in [0, 1] {
        let m = translate_valid(&format!(
            r#"
%struct.T = type {{ [2 x <2 x float>], i32, [3 x float] }}
@g = internal addrspace(3) global [2 x %struct.T] undef, align 8

define internal fastcc void @h(ptr addrspace(3) noundef %q, float %f) #0 {{
entry:
  %p = getelementptr inbounds %struct.T, ptr addrspace(3) %q, i64 {element}, i32 2, i64 2
  store float %f, ptr addrspace(3) %p, align 4
  ret void
}}

define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %o, i32 noundef %i) {{
entry:
  %f = uitofp i32 %i to float
  call fastcc void @h(ptr addrspace(3) noundef @g, float %f)
  %q = getelementptr inbounds [2 x %struct.T], ptr addrspace(3) @g, i64 0, i64 {element}, i32 2, i64 2
  %v = load float, ptr addrspace(3) %q, align 4
  %r = fptoui float %v to i32
  store i32 %r, ptr addrspace(1) %o, align 4
  ret void
}}

attributes #0 = {{ noinline }}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
!4 = !{{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}}
"#
        ));
        let defs = defs(&m);
        let places: Vec<_> = m
            .all_inst_iter()
            .filter(|i| matches!(i.class.opcode, Op::Store | Op::Load))
            .map(|i| place(&m, &defs, id(&i.operands[0])))
            .filter(|(variable, _)| variable == "Workgroup")
            .map(|(_, path)| path)
            .collect();
        assert_eq!(places, [vec![element, 2, 2], vec![element, 2, 2]]);
    }
}

/// Everything stored or copied: (from, to, member path). It must arrive at the path it was read from.
fn moves(m: &Module) -> BTreeSet<(String, String, Vec<u32>)> {
    let defs = defs(m);
    m.all_inst_iter()
        .filter(|i| matches!(i.class.opcode, Op::Store | Op::CopyMemory))
        .map(|i| {
            let source = if i.class.opcode == Op::CopyMemory {
                id(&i.operands[1])
            } else {
                let load = defs[&id(&i.operands[1])];
                assert_eq!(load.class.opcode, Op::Load);
                id(&load.operands[0])
            };
            let (from, from_path) = place(m, &defs, source);
            let (to, to_path) = place(m, &defs, id(&i.operands[0]));
            assert_eq!(from_path, to_path, "{from} -> {to}");
            (from, to, to_path)
        })
        .collect()
}

fn expected_moves(copies: &[(&str, &str)], paths: &[&[u32]]) -> BTreeSet<(String, String, Vec<u32>)> {
    copies
        .iter()
        .flat_map(|(from, to)| paths.iter().map(move |p| (from.to_string(), to.to_string(), p.to_vec())))
        .collect()
}

fn assert_array_indices_in_bounds(m: &Module) {
    let defs = defs(m);
    for chain in m.all_inst_iter().filter(|i| matches!(i.class.opcode, Op::AccessChain | Op::InBoundsAccessChain)) {
        let base = defs[&defs[&id(&chain.operands[0])].result_type.unwrap()];
        let mut ty = defs[&id(&base.operands[1])];
        for op in &chain.operands[1..] {
            let index = constant(&defs, id(op));
            ty = match ty.class.opcode {
                Op::TypeStruct => defs[&id(&ty.operands[index.unwrap() as usize])],
                Op::TypeArray => {
                    let len = constant(&defs, id(&ty.operands[1])).unwrap();
                    assert!(index.is_none_or(|i| i < len), "index {index:?} of an array of {len}: {chain:?}");
                    defs[&id(&ty.operands[0])]
                }
                _ => defs[&id(&ty.operands[0])],
            };
        }
    }
}

#[test]
fn memcpy_past_an_array_in_a_local_struct_stores_the_following_members() {
    let m = translate_valid(include_str!("../../../tests/fixtures/pointers/e-copy-5.ll"));
    assert_array_indices_in_bounds(&m);
    // { [3 x i8], i8, i8 }: c -> tmp, a -> tmp, tmp -> threadgroup tile, tile -> o
    let copies = [("buffer3", "Function"), ("buffer1", "Function"), ("Function", "Workgroup"), ("Workgroup", "buffer0")];
    assert_eq!(moves(&m), expected_moves(&copies, &[&[0, 0], &[0, 1], &[0, 2], &[1], &[2]]));
}

#[test]
fn memcpy_inside_an_array_in_a_local_struct_moves_only_those_elements() {
    let m = translate_valid(
        r#"
%struct.R = type { [3 x i8], i8, i8 }

define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %o, ptr addrspace(1) noundef "air-buffer-no-alias" %a, i32 noundef %i) {
entry:
  %tmp = alloca %struct.R, align 1
  %idx = zext i32 %i to i64
  %t = getelementptr inbounds %struct.R, ptr %tmp, i64 0, i32 0, i64 1
  %src = getelementptr inbounds %struct.R, ptr addrspace(1) %a, i64 %idx, i32 0, i64 1
  %dst = getelementptr inbounds %struct.R, ptr addrspace(1) %o, i64 %idx, i32 0, i64 1
  call void @llvm.memcpy.p0.p1.i64(ptr align 1 %t, ptr addrspace(1) align 1 %src, i64 2, i1 false)
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) align 1 %dst, ptr align 1 %t, i64 2, i1 false)
  ret void
}

declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 5, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"R", !"air.arg_name", !"o"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 5, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"R", !"air.arg_name", !"a"}
!5 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
"#,
    );
    assert_array_indices_in_bounds(&m);
    let copies = [("buffer1", "Function"), ("Function", "buffer0")];
    assert_eq!(moves(&m), expected_moves(&copies, &[&[0, 1], &[0, 2]]));
}

fn local_indices(defs: &HashMap<Word, &Instruction>, ptr: &Operand, thread: u64) -> Vec<u64> {
    let mut base = defs[&id(ptr)];
    let mut path = Vec::new();
    while matches!(base.class.opcode, Op::AccessChain | Op::InBoundsAccessChain | Op::CopyObject) {
        path.splice(0..0, base.operands[1..].iter().map(|op| eval(defs, id(op), thread)));
        base = defs[&id(&base.operands[0])];
    }
    assert_eq!(base.operands[0], Operand::StorageClass(StorageClass::Function));
    path
}

const SAVED_TAIL: &str = r#"
%struct.Item = type { i32, [3 x i32], <4 x i32> }
define void @k(i32 %tid) {
entry:
  %x = alloca [12 x %struct.Item], align 16
  %saved = alloca [28 x i8], align 4
  %box = getelementptr [28 x i8], ptr %saved, i32 0, i32 0
  %i = and i32 %tid, 7
  %j = add i32 %i, 1
  %a = getelementptr [12 x %struct.Item], ptr %x, i32 0, i32 %i, i32 1
  %src = bitcast ptr %a to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr %box, ptr %src, i64 28, i1 false)
  %prev = getelementptr [12 x %struct.Item], ptr %x, i32 0, i32 %j
  %next = getelementptr [12 x %struct.Item], ptr %x, i32 0, i32 %i
  call void @llvm.memcpy.p0.p0.i64(ptr %next, ptr %prev, i64 32, i1 false)
  %b = getelementptr [12 x %struct.Item], ptr %x, i32 0, i32 %j, i32 1
  %dst = bitcast ptr %b to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %box, i64 28, i1 false)
  ret void
}
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"tid"}
"#;

#[test]
fn memcpy_saved_record_tail_keeps_members_across_padding() {
    for count in [3, 2] {
        let m = translate_valid(&SAVED_TAIL.replace("[3 x i32]", &format!("[{count} x i32]")));
        let defs = defs(&m);
        let path = |ptr| local_indices(&defs, ptr, 4);
        let mut copies = Vec::new();
        for inst in m.all_inst_iter() {
            let [dst, src, ..] = inst.operands.as_slice() else { continue };
            match inst.class.opcode {
                Op::CopyMemory => copies.push((path(src), path(dst))),
                Op::Store => {
                    let load = defs[&id(src)];
                    assert_eq!(load.class.opcode, Op::Load);
                    copies.push((path(&load.operands[0]), path(dst)));
                }
                _ => {}
            }
        }
        let fields = (0..count).map(|i| vec![1, i]).chain([vec![2]]);
        let mut expected: Vec<_> = fields.clone().map(|field| ([vec![4], field.clone()].concat(), field)).collect();
        expected.push((vec![5], vec![4]));
        expected.extend(fields.map(|field| (field.clone(), [vec![5], field].concat())));
        assert_eq!(copies, expected);
    }
}

#[test]
fn a_copy_of_padding_alone_does_nothing_and_a_byte_tail_is_saved() {
    // Nine bytes from offset 7: a byte, a short, two bytes of padding, a float.
    const NODE: &str = r#"
%struct.Node = type { i32, [4 x i8], i16, float }
define void @k(i32 %tid) {
entry:
  %x = alloca [6 x %struct.Node], align 4
  %saved = alloca [9 x i8], align 1
  %i = and i32 %tid, 3
  %a = getelementptr [6 x %struct.Node], ptr %x, i32 0, i32 %i, i32 1, i32 3
  call void @llvm.memcpy.p0.p0.i64(ptr %saved, ptr %a, i64 9, i1 false)
  %b = getelementptr [6 x %struct.Node], ptr %x, i32 0, i32 5, i32 1, i32 3
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %saved, i64 9, i1 false)
  ret void
}
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"tid"}
"#;
    let paths = |ll: &str| {
        let m = translate_valid(ll);
        let defs = defs(&m);
        m.all_inst_iter().filter(|i| i.class.opcode == Op::Store)
            .map(|i| local_indices(&defs, &i.operands[0], 2)).collect::<Vec<_>>()
    };
    assert_eq!(paths(NODE), [vec![1, 3], vec![2], vec![3], vec![5, 1, 3], vec![5, 2], vec![5, 3]]);
    // Bytes 10 to 15 of a cell are padding.
    let gap = NODE.replace("%struct.Node = type { i32, [4 x i8], i16, float }", "@x = internal addrspace(3) global [6 x { <2 x i32>, i16 }] zeroinitializer");
    let (head, rest) = gap.split_once("  %x = alloca").unwrap();
    let (_, tail) = rest.split_once("  ret void").unwrap();
    assert_eq!(paths(&format!(r#"{head}  %i = and i32 %tid, 3
  %a = getelementptr [6 x {{ <2 x i32>, i16 }}], ptr addrspace(3) @x, i32 0, i32 %i
  %p = getelementptr i8, ptr addrspace(3) %a, i64 10
  %b = getelementptr [6 x {{ <2 x i32>, i16 }}], ptr addrspace(3) @x, i32 0, i32 5
  %q = getelementptr i8, ptr addrspace(3) %b, i64 10
  call void @llvm.memmove.p3.p3.i64(ptr addrspace(3) %q, ptr addrspace(3) %p, i64 6, i1 false)
  ret void{tail}declare void @llvm.memmove.p3.p3.i64(ptr addrspace(3), ptr addrspace(3), i64, i1)
"#)), Vec::<Vec<u64>>::new());
}

#[test]
fn memcpy_saved_tail_cutting_a_vector_lane_is_refused() {
    let ll = SAVED_TAIL.replace("i64 28", "i64 27");
    let err = crate::translate_native_no_retry(&ll, Stage::Kernel).unwrap_err();
    assert!(err.contains("unresolved external shader function: llvm.memcpy.p0.p0.i64"), "{err}");
}

const BUFFER_TO_ARRAY: &str = include_str!("../../../tests/fixtures/buffer-to-array.ll");

fn local_array_stores(m: &Module) -> Vec<(u32, Word)> {
    let defs = defs(m);
    let mut stores = Vec::new();
    for inst in m.all_inst_iter() {
        assert!(!matches!(inst.class.opcode, Op::CopyMemory | Op::FunctionCall));
        if inst.class.opcode != Op::Store {
            continue;
        }
        let ptr = defs[&id(&inst.operands[0])];
        let ty = defs[&ptr.result_type.unwrap()];
        if ty.operands[0] != Operand::StorageClass(StorageClass::Function) {
            continue;
        }
        assert!(matches!(ptr.class.opcode, Op::AccessChain | Op::InBoundsAccessChain));
        assert_eq!(ptr.operands.len(), 2);
        assert_eq!(defs[&id(&inst.operands[1])].result_type, Some(id(&ty.operands[1])));
        stores.push((constant(&defs, id(&ptr.operands[1])).unwrap(), id(&inst.operands[1])));
    }
    stores
}

fn local_array_writes(m: &Module) -> Vec<u32> {
    local_array_stores(m).into_iter().map(|(index, _)| index).collect()
}

#[test]
fn memcpy_dynamic_buffer_to_local_array() {
    let m = translate(BUFFER_TO_ARRAY);
    assert_eq!(local_array_writes(&m), [0, 1, 2, 3, 4, 5, 6, 7]);
    assert_eq!(buffer_accesses(&m, Op::Load).len(), 8);
}

#[test]
fn memcpy_prefix_keeps_local_tail() {
    // Initialize all eight elements from b before overwriting four from a.
    let ll = BUFFER_TO_ARRAY.replace(
        "  %off =",
        "  call void @llvm.memcpy.p0.p1.i64(ptr %arr, ptr addrspace(1) %b, i64 32, i1 false)\n  %off =",
    ).replace("%src, i64 32", "%src, i64 16");
    assert_eq!(local_array_writes(&translate(&ll)), [0, 1, 2, 3, 4, 5, 6, 7, 0, 1, 2, 3]);

    let offset = ll.replace(
        "ptr align 4 %arr,", "ptr align 4 %start,",
    ).replace("  %off =", "  %start = getelementptr [8 x i32], ptr %arr, i64 0, i64 2\n  %off =");
    assert_eq!(local_array_writes(&translate(&offset)), [0, 1, 2, 3, 4, 5, 6, 7, 2, 3, 4, 5]);
}

#[test]
fn memcpy_i16_starts_at_high_halfword() {
    let ll = BUFFER_TO_ARRAY.replace("[8 x i32]", "[8 x i16]")
        .replace("getelementptr i32, ptr addrspace(1) %a, i64 %off64", "getelementptr i8, ptr addrspace(1) %a, i64 2")
        .replace("align 4 %src, i64 32", "align 2 %src, i64 16")
        .replace("load i32, ptr %p1, align 4", "load i16, ptr %p1, align 2")
        .replace("load i32, ptr %p2, align 4", "load i16, ptr %p2, align 2")
        .replace("%res = add i32 %v1, %v2", "%sum = add i16 %v1, %v2\n  %res = zext i16 %sum to i32");
    let m = translate(&ll);
    assert_eq!(local_array_writes(&m), [0, 1, 2, 3, 4, 5, 6, 7]);
    let defs = defs(&m);
    let halves = m.all_inst_iter()
        .filter(|i| i.class.opcode == Op::Store)
        .map(|store| defs[&id(&store.operands[1])])
        .filter(|value| value.class.opcode == Op::CompositeExtract)
        .map(|value| value.operands[1].clone())
        .collect::<Vec<_>>();
    assert_eq!(halves, [1, 0, 1, 0, 1, 0, 1, 0].map(Operand::LiteralBit32));
}

#[test]
fn memcpy_unaligned_array_elements() {
    let (head, body) = BUFFER_TO_ARRAY.split_once("entry:").unwrap();
    let (_, tail) = body.split_once("  ret void").unwrap();
    for (scalar, size) in [("i8", 1), ("i16", 2), ("i32", 4), ("i64", 8), ("half", 2), ("float", 4)] {
        for lanes in [1, 2, 4] {
            let elem = if lanes == 1 { scalar.to_string() } else { format!("<{lanes} x {scalar}>") };
            let bytes = 2 * size * lanes;
            let ll = format!("{head}entry:
  %arr = alloca [4 x {elem}], align 32
  %dst = getelementptr [4 x {elem}], ptr %arr, i64 0, i64 1
  %src = getelementptr i8, ptr addrspace(1) %a, i64 1
  call void @llvm.memcpy.p0.p1.i64(ptr %dst, ptr addrspace(1) %src, i64 {bytes}, i1 false)
  ret void{tail}");
            let spv = super::super::emit_vulkan_spirv(&ll).unwrap();
            assert_eq!(local_array_writes(&load_bytes(&spv).unwrap()), [1, 2], "{elem}");
        }
    }
}

#[test]
fn memcpy_rejects_partial_or_excessive_array_copies() {
    for (count, bytes) in [(8, 15), (8, 36), (257, 1028)] {
        let ll = BUFFER_TO_ARRAY.replace("[8 x i32]", &format!("[{count} x i32]"))
            .replace("%src, i64 32", &format!("%src, i64 {bytes}"));
        let err = crate::translate_native_no_retry(&ll, Stage::Kernel).unwrap_err();
        assert!(err.contains("unresolved external shader function: llvm.memcpy.p0.p1.i64"), "{err}");
    }
}

const MEMMOVE: &str = include_str!("../../../tests/fixtures/memmove.ll");
const MEMSET: &str = include_str!("../../../tests/fixtures/memset.ll");

const RECORD_MOVE: &str = r#"
%R = type { i32, [4 x i32], [4 x i8] }
define void @k(i32 %i) {
entry:
  %x = alloca [5 x %R], align 4
  %j = urem i32 %i, 5
  %a = getelementptr inbounds [5 x %R], ptr %x, i64 0, i32 %j
  %k = and i32 %i, 3
  %b = getelementptr inbounds [5 x %R], ptr %x, i64 0, i32 %k
  %src = bitcast ptr %a to ptr
  %dst = bitcast ptr %b to ptr
  call void @llvm.memmove.p0.p0.i64(ptr %dst, ptr %src, i64 24, i1 false)
  ret void
}
declare void @llvm.memmove.p0.p0.i64(ptr, ptr, i64, i1)
"#;

#[test]
fn bytem_q02_copies_then_moves_a_local_record() {
    translate_valid(include_str!("../../../tests/fixtures/constant-tables/record_move02.ll"));
}

#[test]
fn local_memmove_snapshots_every_record_leaf_before_storing() {
    let nested = RECORD_MOVE.replace("i32, [4 x i32], [4 x i8]", "[2 x <2 x i16>], i32")
        .replace("i64 24", "i64 12");
    let fields: &[&[u64]] = &[&[0], &[1, 0], &[1, 1], &[1, 2], &[1, 3], &[2, 0], &[2, 1], &[2, 2], &[2, 3]];
    let lanes: &[&[u64]] = &[&[0, 0, 0], &[0, 0, 1], &[0, 1, 0], &[0, 1, 1], &[1]];
    for (ll, paths) in [(RECORD_MOVE, fields), (nested.as_str(), lanes)] {
        let m = load_bytes(&super::super::emit_vulkan_spirv(ll).unwrap()).unwrap();
        let defs = defs(&m);
        let ops: Vec<_> = m.all_inst_iter()
            .filter(|i| matches!(i.class.opcode, Op::Load | Op::Store | Op::CopyMemory))
            .collect();
        assert_eq!(ops.len(), 2 * paths.len());
        let (loads, stores) = ops.split_at(paths.len());
        for ((load, store), path) in loads.iter().zip(stores).zip(paths) {
            assert_eq!(load.class.opcode, Op::Load);
            assert_eq!(store.class.opcode, Op::Store);
            assert_eq!(id(&store.operands[1]), load.result_id.unwrap());
            for thread in [2, 4] {
                let src = local_indices(&defs, &load.operands[0], thread);
                let dst = local_indices(&defs, &store.operands[0], thread);
                assert_eq!((src[0], dst[0]), (thread % 5, thread & 3));
                assert_eq!(&src[1..], *path);
                assert_eq!(&dst[1..], *path);
            }
        }
    }
}

#[test]
fn local_record_memmove_takes_a_part_or_another_array_but_no_element_past_the_end() {
    let other = RECORD_MOVE.replace("  %b =", "  %y = alloca [5 x %R], align 4\n  %b =")
        .replace("ptr %x, i64 0, i32 %k", "ptr %y, i64 0, i32 %k");
    for (ll, leaves) in [(RECORD_MOVE.replace("i64 24", "i64 20"), 5), (other, 9)] {
        let m = load_bytes(&super::super::emit_vulkan_spirv(&ll).unwrap()).unwrap();
        let ops: Vec<_> = m.all_inst_iter().map(|i| i.class.opcode).filter(|op| matches!(op, Op::Load | Op::Store)).collect();
        assert_eq!(ops, [vec![Op::Load; leaves], vec![Op::Store; leaves]].concat());
    }
    for ll in [RECORD_MOVE.replace("i1 false", "i1 true"), RECORD_MOVE.replace("i32 %k", "i32 5")] {
        let err = super::super::emit_vulkan_spirv(&ll).unwrap_err();
        assert!(err.contains("unsupported memmove"), "{err}");
    }
}

#[test]
fn local_memmove_snapshots_overlapping_elements() {
    let typed = MEMMOVE.replace("i8, ptr %buf, i64 4", "[8 x i32], ptr %buf, i64 0, i64 1")
        .replace("i64 24", "i64 16");
    let left = typed.replace("ptr %dst, ptr %buf", "ptr %buf, ptr %dst");
    // The byte GEP names an element too, so the array keeps its i32 storage.
    for (ll, initial, src, dst, count) in [
        (MEMMOVE, 8usize, 0u32, 1u32, 6usize),
        (typed.as_str(), 8, 0, 1, 4),
        (left.as_str(), 8, 1, 0, 4),
    ] {
        let m = translate(ll);
        let defs = defs(&m);
        let stores = local_array_stores(&m);
        let moved = &stores[initial..];
        assert_eq!(moved.len(), count);
        let mut loads = Vec::new();
        for inst in m.all_inst_iter() {
            if inst.class.opcode == Op::Store && id(&inst.operands[1]) == moved[0].1 {
                break;
            }
            if inst.class.opcode == Op::Load {
                let ptr = defs[&id(&inst.operands[0])];
                let ty = defs[&ptr.result_type.unwrap()];
                if ty.operands[0] == Operand::StorageClass(StorageClass::Function) {
                    let index = constant(&defs, id(&ptr.operands[1])).unwrap();
                    loads.push((index, inst.result_id.unwrap()));
                }
            }
        }
        assert_eq!(loads.len(), count);
        for (i, (index, value)) in loads.into_iter().enumerate() {
            assert_eq!(index, src + i as u32);
            assert_eq!(moved[i], (dst + i as u32, value));
        }
    }
}

#[test]
fn local_memset_repeats_byte_only_in_middle() {
    let typed = MEMSET.replace("[4 x i32]", "[8 x i32]")
        .replace("i8, ptr %buf, i64 4", "[8 x i32], ptr %buf, i64 0, i64 1")
        .replace("i64 16", "i64 32")
        .replace("and i32 %i, 3", "and i32 %i, 7");
    let pattern = typed.replace("i8 -1", "i8 53");
    let partial = MEMSET.replace("i8 -1, i64 8", "i8 -1, i64 7");
    for (ll, initial, range, bits) in [
        (MEMSET, 16usize, 4u32..12, 0xffu32),
        (partial.as_str(), 16, 4..11, 0xff),
        (typed.as_str(), 8, 1..3, 0xffff_ffff),
        (pattern.as_str(), 8, 1..3, 0x3535_3535),
    ] {
        let m = translate(ll);
        let defs = defs(&m);
        let stores = local_array_stores(&m);
        let filled: Vec<_> = stores[initial..].iter()
            .map(|&(index, value)| (index, constant(&defs, value).unwrap()))
            .collect();
        assert_eq!(filled, range.map(|index| (index, bits)).collect::<Vec<_>>());
    }
}

#[test]
fn local_memset_fills_the_numbers_of_nested_arrays_and_records() {
    let ll = |ty: &str, path: &str, byte: i32, len: u32| {
        format!(
            "define void @k(i32 %i) {{\nentry:\n  %x = alloca {ty}, align 8\n  %d = getelementptr inbounds {ty}, ptr %x, i64 0{path}\n\
             \x20 call void @llvm.memset.p0.i64(ptr %d, i8 {byte}, i64 {len}, i1 false)\n  ret void\n}}\n\
             declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)\n"
        )
    };
    let mixed = "{ i16, half, float, <2 x i16>, [2 x [2 x i8]] }";
    let all: &[(&[u64], u32)] = &[
        (&[0], 0x3535), (&[1], 0x3535), (&[2], 0x3535_3535), (&[3, 0], 0x3535), (&[3, 1], 0x3535),
        (&[4, 0, 0], 0x35), (&[4, 0, 1], 0x35), (&[4, 1, 0], 0x35), (&[4, 1, 1], 0x35),
    ];
    for (path, len, want) in [("", 16, all), (", i32 1", 6, &all[1..3]), (", i32 3", 7, &all[3..8])] {
        let m = load_bytes(&super::super::emit_vulkan_spirv(&ll(mixed, path, 53, len)).unwrap()).unwrap();
        let defs = defs(&m);
        let stores: Vec<_> = m.all_inst_iter().filter(|i| i.class.opcode == Op::Store)
            .map(|i| (local_indices(&defs, &i.operands[0], 0), constant(&defs, id(&i.operands[1])).unwrap()))
            .collect();
        assert_eq!(stores, want.iter().map(|(path, bits)| (path.to_vec(), *bits)).collect::<Vec<_>>());
    }
    // no member holds these bytes, so only zero may be left out
    for (ty, len) in [("{ i8, i16 }", 4), ("{ i32, i8 }", 8), ("[2 x { i16, i8 }]", 8), ("[2 x <3 x i32>]", 32)] {
        assert!(super::super::emit_vulkan_spirv(&ll(ty, "", 0, len)).is_ok(), "{ty}");
        assert!(super::super::emit_vulkan_spirv(&ll(ty, "", 53, len)).is_err(), "{ty}");
    }
}

#[test]
fn local_memmove_rejects_partial_elements() {
    for ll in [
        MEMMOVE.replace("i64 24", "i64 15"),
        MEMMOVE.replace("i64 4", "i64 2"),
    ] {
        let err = crate::translate_native_no_retry(&ll, Stage::Kernel).unwrap_err();
        assert!(err.contains("llvm.memmove.p0.p0.i64"), "{err}");
    }
}

#[test]
fn local_memory_intrinsics_reject_unsafe_ranges_and_fills() {
    let oversized = MEMMOVE.replace("[8 x i32]", "[258 x i32]")
        .replace("i8, ptr %buf, i64 4", "[258 x i32], ptr %buf, i64 0, i64 1")
        .replace("i64 24", "i64 1028");
    for ll in [
        oversized,
        MEMMOVE.replace("i64 24", "i64 32"),
        MEMMOVE.replace("i64 24, i1 false", "i64 24, i1 true"),
        MEMMOVE.replace("i64 4", "i32 %i"),
        MEMSET.replace("i8 -1, i64 8", "i8 -1, i64 13"),
        MEMSET.replace("i64 8, i1 false", "i64 8, i1 true"),
        MEMSET.replace("  %mid =", "  %byte = trunc i32 %i to i8\n  %mid =")
            .replace("i8 -1", "i8 %byte"),
    ] {
        let err = crate::translate_native_no_retry(&ll, Stage::Kernel).unwrap_err();
        let intrinsic = if ll.contains("@llvm.memmove.") { "llvm.memmove." } else { "llvm.memset." };
        assert!(err.contains(intrinsic), "{err}");
    }
}

#[test]
fn natural_layout_packed_struct_matches_ordinary_struct_spirv() {
    let packed = r#"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

%Natural = type <{ <4 x float>, i32, float, float, [4 x i8] }>

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %out, i32 %i) {
entry:
  %idx = zext i32 %i to i64
  %p = getelementptr inbounds %Natural, ptr addrspace(1) %a, i64 %idx, i32 1
  %v = load i32, ptr addrspace(1) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11, !90}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 32, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"Natural", !"air.arg_name", !"a"}
!11 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!90 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
"#;
    let ordinary = packed.replace("<{ <4 x float>, i32, float, float, [4 x i8] }>", "{ <4 x float>, i32, float, float, [4 x i8] }");
    let packed_spv = crate::translate_native_no_retry(packed, Stage::Kernel).expect("translate packed");
    let ordinary_spv = crate::translate_native_no_retry(&ordinary, Stage::Kernel).expect("translate ordinary");
    assert_eq!(packed_spv, ordinary_spv);
}

/// Value of an index expression for thread `i` of a dispatch that starts at 0.
fn eval(defs: &HashMap<Word, &Instruction>, word: Word, i: u64) -> u64 {
    let inst = defs[&word];
    let arg = |n: usize| eval(defs, id(&inst.operands[n]), i);
    match inst.class.opcode {
        Op::Constant => match inst.operands[0] {
            Operand::LiteralBit32(v) => u64::from(v),
            Operand::LiteralBit64(v) => v,
            ref other => panic!("not an integer: {other:?}"),
        },
        // GlobalInvocationId.x; the only load left in an index is the dispatch origin, which is 0
        Op::CompositeExtract | Op::FunctionParameter => i,
        Op::Load => {
            let pointer = defs[&defs[&id(&inst.operands[0])].result_type.unwrap()];
            assert_eq!(pointer.operands[0], Operand::StorageClass(StorageClass::PushConstant));
            0
        }
        Op::CopyObject | Op::UConvert | Op::SConvert => arg(0),
        Op::ConstantNull | Op::ConstantFalse => 0,
        Op::ConstantTrue => 1,
        Op::LogicalNot => u64::from(arg(0) == 0),
        Op::INotEqual => u64::from(arg(0) != arg(1)),
        Op::ISub => arg(0).wrapping_sub(arg(1)),
        Op::IAdd => arg(0) + arg(1),
        Op::IMul => arg(0) * arg(1),
        Op::UDiv => arg(0) / arg(1),
        Op::UMod => arg(0) % arg(1),
        Op::BitwiseAnd => arg(0) & arg(1),
        Op::ShiftRightLogical => arg(0) >> arg(1),
        Op::IEqual => u64::from(arg(0) == arg(1)),
        Op::ULessThan => u64::from(arg(0) < arg(1)),
        Op::Select => if arg(0) != 0 { arg(1) } else { arg(2) },
        other => panic!("index through {other:?}"),
    }
}

#[test]
fn native_ptrtoint_variable_offsets() {
    let ll = r#"
target triple = "spirv-unknown-vulkan1.2"
@a = internal addrspace(2) constant [8 x i32] zeroinitializer, align 4
@b = internal addrspace(2) constant [8 x i32] zeroinitializer, align 4
@tg = internal addrspace(3) global [8 x i32] undef, align 4

define i64 @k(i32 %i) {
entry:
  %local = alloca [8 x i32], align 4
  %p = getelementptr [8 x i32], ptr addrspace(2) @a, i64 0, i64 7
  %q = getelementptr [8 x i32], ptr addrspace(2) @a, i64 0, i64 1
  %x = ptrtoint ptr addrspace(2) %p to i64
  %y = ptrtoint ptr addrspace(2) %q to i64
  %diff = sub i64 %x, %y
  ret i64 %diff
}
"#;
    let run = |source: &str, i| {
        let m = load_bytes(super::super::emit_vulkan_spirv(source).expect("emit")).unwrap();
        let ret = m.all_inst_iter().find(|op| op.class.opcode == Op::ReturnValue).unwrap();
        eval(&defs(&m), id(&ret.operands[0]), i)
    };
    assert_eq!(run(ll, 0), 24);
    let trunc = ll.replace("i64 @k", "i32 @k")
        .replace("ret i64 %diff", "%low = trunc i64 %diff to i32\n  ret i32 %low");
    assert_eq!(run(&trunc, 0), 24);
    let back = ll.replace(
        "%q = getelementptr [8 x i32], ptr addrspace(2) @a, i64 0, i64 1",
        "%q = getelementptr i32, ptr addrspace(2) %p, i64 -1",
    );
    assert_eq!(run(&back, 0), 4);
    let dynamic = ll.replace("i64 7", "i32 %i");
    for (ptr, root) in [("ptr addrspace(2)", "@a"), ("ptr addrspace(3)", "@tg"), ("ptr", "%local")] {
        let source = dynamic.replace("ptr addrspace(2) @a", &format!("ptr addrspace(2) {root}"))
            .replace("ptr addrspace(2)", ptr);
        assert_eq!(run(&source, 6), 20);
        assert_eq!(run(&source, 2), 4);
    }
    let low = ll.replace("i64 @k", "i32 @k").replace("to i64", "to i32")
        .replace("sub i64 %x, %y", "and i32 %x, 15").replace("ret i64", "ret i32");
    assert_eq!(run(&low, 0), 12);
    let nonnull = ll.replace("i64 @k", "i1 @k").replace("sub i64 %x, %y", "icmp ne i64 %y, 0")
        .replace("ret i64", "ret i1");
    assert_eq!(run(&nonnull, 0), 1);
    let direct = nonnull.replace("icmp ne i64 %y, 0", "icmp ne ptr addrspace(2) %q, null");
    assert_eq!(run(&direct, 0), 1);
    let null = nonnull.replace("ptr addrspace(2) %q to", "ptr addrspace(2) null to");
    assert_eq!(run(&null, 0), 0);
    let buffer = nonnull.replace("i32 %i", "ptr addrspace(1) %buf")
        .replace("ptr addrspace(2) %q to", "ptr addrspace(1) %buf to")
        + "\n!air.kernel = !{!0}\n!0 = !{ptr @k, !1, !1}\n!1 = !{}\n";
    assert_eq!(run(&buffer, 0), 1);
    let address = ll.replace("i64 7", "i64 0").replace("@a, i64 0, i64 1", "@b, i64 0, i64 0");
    let a = run(&address.replace("ret i64 %diff", "ret i64 %x"), 0);
    let b = run(&address.replace("ret i64 %diff", "ret i64 %y"), 0);
    assert!(a > 0 && b > 0 && a % 16 == 0 && b % 16 == 0 && a.abs_diff(b) >= 32);
    assert_eq!(run(&address, 0), a.wrapping_sub(b));
}

/// The byte offsets thread `i` loads or stores in the byte-addressed storage class `place`.
/// Every such access must go to one byte.
fn byte_offsets(m: &Module, op: Op, place: &str, i: u64) -> Vec<u64> {
    let defs = defs(m);
    let mut offsets = Vec::new();
    for inst in m.all_inst_iter().filter(|inst| inst.class.opcode == op) {
        let chain = defs[&id(&inst.operands[0])];
        if !matches!(chain.class.opcode, Op::AccessChain | Op::InBoundsAccessChain) {
            continue;
        }
        let base = id(&chain.operands[0]);
        let pointer = defs[&chain.result_type.unwrap()];
        let name = match (binding(m, base), &pointer.operands[0]) {
            (Some(b), _) => format!("buffer{b}"),
            (None, Operand::StorageClass(class)) => format!("{class:?}"),
            other => panic!("not a pointer: {other:?}"),
        };
        if name == place {
            let value = defs[&id(&pointer.operands[1])];
            assert_eq!(value.operands[0], Operand::LiteralBit32(8), "{place} is read as words");
            offsets.push(eval(&defs, id(chain.operands.last().unwrap()), i));
        }
    }
    offsets.sort_unstable();
    offsets
}

/// Enough of a SPIR-V interpreter to run a packed fixture as thread `i`.
struct Run<'a> {
    defs: HashMap<Word, &'a Instruction>,
    m: &'a Module,
    values: HashMap<Word, Vec<u8>>,
    pointers: HashMap<Word, (Word, usize, Word)>,
    memory: HashMap<Word, Vec<u8>>,
    /// Byte ranges of memory reads and writes, by variable.
    touched: Vec<(Word, usize, usize)>,
}

impl Run<'_> {
    fn word(&self, ty: Word, operand: usize) -> Word {
        match self.defs[&ty].operands[operand] {
            Operand::IdRef(v) | Operand::LiteralBit32(v) => v,
            ref other => panic!("{other:?}"),
        }
    }

    fn decoration(&self, target: Word, kind: Decoration, member: Option<u32>) -> Option<u32> {
        self.m.annotations.iter().find_map(|a| match (member, a.operands.as_slice()) {
            (None, [Operand::IdRef(t), Operand::Decoration(d), Operand::LiteralBit32(v)])
                if *t == target && *d == kind => Some(*v),
            (Some(m), [Operand::IdRef(t), Operand::LiteralBit32(at), Operand::Decoration(d), Operand::LiteralBit32(v)])
                if *t == target && *at == m && *d == kind => Some(*v),
            _ => None,
        })
    }

    /// (type, byte offset) of element `index` of a composite type.
    fn element(&self, ty: Word, index: usize) -> (Word, usize) {
        let def = self.defs[&ty];
        match def.class.opcode {
            Op::TypeStruct => {
                let member = id(&def.operands[index]);
                let at = self.decoration(ty, Decoration::Offset, Some(index as u32)).map_or_else(
                    || (0..index).map(|k| self.size(id(&def.operands[k]))).sum(),
                    |at| at as usize,
                );
                (member, at)
            }
            _ => {
                let elem = id(&def.operands[0]);
                let stride = self.decoration(ty, Decoration::ArrayStride, None);
                (elem, index * stride.map_or_else(|| self.size(elem), |s| s as usize))
            }
        }
    }

    fn size(&self, ty: Word) -> usize {
        match self.defs[&ty].class.opcode {
            Op::TypeBool => 1,
            Op::TypeInt => self.word(ty, 0) as usize / 8,
            Op::TypeVector => self.word(ty, 1) as usize * self.size(self.word(ty, 0)),
            Op::TypeArray => {
                let len = self.number(self.word(ty, 1)) as usize;
                self.element(ty, len).1
            }
            Op::TypeStruct => {
                let last = self.defs[&ty].operands.len() - 1;
                let (member, at) = self.element(ty, last);
                at + self.size(member)
            }
            other => panic!("size of {other:?}"),
        }
    }

    fn bytes(&self, value: Word) -> Vec<u8> {
        if let Some(bytes) = self.values.get(&value) {
            return bytes.clone();
        }
        let def = self.defs[&value];
        let mut bytes = match def.class.opcode {
            Op::Constant => match def.operands[0] {
                Operand::LiteralBit32(v) => u64::from(v),
                Operand::LiteralBit64(v) => v,
                ref other => panic!("{other:?}"),
            }
            .to_le_bytes()
            .to_vec(),
            Op::ConstantTrue => vec![1],
            Op::ConstantComposite => def.operands.iter().flat_map(|o| self.bytes(id(o))).collect(),
            Op::ConstantFalse | Op::ConstantNull | Op::Undef => Vec::new(),
            other => panic!("value of {other:?}"),
        };
        bytes.resize(self.size(def.result_type.unwrap()), 0);
        bytes
    }

    fn number(&self, value: Word) -> u64 {
        let mut bytes = self.bytes(value);
        bytes.resize(8, 0);
        u64::from_le_bytes(bytes.try_into().unwrap())
    }

    fn step(&mut self, inst: &Instruction) {
        let arg = |n: usize| id(&inst.operands[n]);
        let literal = |n: usize| match inst.operands[n] {
            Operand::LiteralBit32(v) => v as usize,
            ref other => panic!("{other:?}"),
        };
        let op = inst.class.opcode;
        if op == Op::Store {
            let (var, at, _) = self.pointers[&arg(0)];
            let value = self.bytes(arg(1));
            self.touched.push((var, at, value.len()));
            self.memory.get_mut(&var).unwrap()[at..at + value.len()].copy_from_slice(&value);
            return;
        }
        let Some(result) = inst.result_id else {
            assert_eq!(op, Op::SelectionMerge);
            return;
        };
        let ty = inst.result_type.unwrap();
        if matches!(op, Op::AccessChain | Op::InBoundsAccessChain) {
            let (var, mut at, mut pointee) = self.pointers[&arg(0)];
            for index in 1..inst.operands.len() {
                let (next, offset) = self.element(pointee, self.number(arg(index)) as usize);
                (pointee, at) = (next, at + offset);
            }
            self.pointers.insert(result, (var, at, pointee));
            return;
        }
        let n = |k: usize| self.number(arg(k));
        let value = match op {
            Op::Load | Op::AtomicAnd | Op::AtomicOr => {
                let (var, at, _) = self.pointers[&arg(0)];
                let size = self.size(ty);
                let old = self.memory[&var][at..at + size].to_vec();
                self.touched.push((var, at, size));
                if op != Op::Load {
                    let with = self.bytes(arg(3));
                    for (k, byte) in with.iter().enumerate() {
                        let cell = &mut self.memory.get_mut(&var).unwrap()[at + k];
                        *cell = if op == Op::AtomicAnd { *cell & byte } else { *cell | byte };
                    }
                }
                old
            }
            Op::Bitcast | Op::CopyObject => self.bytes(arg(0)),
            Op::CompositeConstruct => {
                (0..inst.operands.len()).flat_map(|k| self.bytes(arg(k))).collect()
            }
            Op::CompositeExtract | Op::CompositeInsert | Op::VectorExtractDynamic => {
                let whole = if op == Op::CompositeInsert { arg(1) } else { arg(0) };
                let whole_ty = self.defs[&whole].result_type.unwrap();
                let index = match op {
                    Op::VectorExtractDynamic => n(1) as usize,
                    Op::CompositeInsert => literal(2),
                    _ => literal(1),
                };
                let (member, at) = self.element(whole_ty, index);
                let mut bytes = self.bytes(whole);
                if op == Op::CompositeInsert {
                    let part = self.bytes(arg(0));
                    bytes[at..at + part.len()].copy_from_slice(&part);
                    bytes
                } else {
                    bytes[at..at + self.size(member)].to_vec()
                }
            }
            Op::Select => self.bytes(arg(if n(0) != 0 { 1 } else { 2 })),
            _ => match op {
                Op::UConvert => n(0),
                Op::SConvert => {
                    let free = 64 - 8 * self.size(self.defs[&arg(0)].result_type.unwrap()) as u32;
                    ((n(0) << free) as i64 >> free) as u64
                }
                Op::BitwiseAnd => n(0) & n(1),
                Op::BitwiseOr => n(0) | n(1),
                Op::BitwiseXor => n(0) ^ n(1),
                Op::IAdd => n(0).wrapping_add(n(1)),
                Op::IMul => n(0).wrapping_mul(n(1)),
                Op::UDiv => n(0) / n(1),
                Op::UMod => n(0) % n(1),
                Op::ShiftLeftLogical => n(0).checked_shl(n(1) as u32).unwrap_or(0),
                Op::ShiftRightLogical => n(0).checked_shr(n(1) as u32).unwrap_or(0),
                Op::IEqual => u64::from(n(0) == n(1)),
                Op::INotEqual => u64::from(n(0) != n(1)),
                Op::ULessThan => u64::from(n(0) < n(1)),
                Op::ULessThanEqual => u64::from(n(0) <= n(1)),
                Op::LogicalNot => u64::from(n(0) == 0),
                other => panic!("run {other:?}"),
            }
            .to_le_bytes()[..self.size(ty).min(8)]
                .to_vec(),
        };
        self.values.insert(result, value);
    }
}

fn binding(m: &Module, variable: Word) -> Option<u32> {
    m.annotations.iter().find_map(|a| match a.operands.as_slice() {
        [Operand::IdRef(t), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(b)] if *t == variable => Some(*b),
        _ => None,
    })
}

const MEMORY: usize = 1024;

/// Run thread `i` with `fill(binding, byte)` in the buffers. Returns every buffer afterwards and
/// the byte ranges touched in them.
pub(super) fn run_thread(m: &Module, i: u64, fill: &dyn Fn(u32, usize) -> u8) -> (Vec<Vec<u8>>, Vec<(u32, usize, usize)>) {
    let mut run = Run {
        defs: defs(m),
        m,
        values: HashMap::default(),
        pointers: HashMap::default(),
        memory: HashMap::default(),
        touched: Vec::new(),
    };
    let entry = &m.functions[0];
    let variables: Vec<&Instruction> = m
        .all_inst_iter()
        .filter(|inst| inst.class.opcode == Op::Variable)
        .collect();
    for var in variables {
        let result = var.result_id.unwrap();
        let pointee = run.word(var.result_type.unwrap(), 1);
        let mut memory = vec![0; MEMORY];
        if let Some(b) = binding(m, result) {
            memory.iter_mut().enumerate().for_each(|(k, byte)| *byte = fill(b, k));
        } else if var.operands[0] == Operand::StorageClass(StorageClass::Input) {
            memory[..8].copy_from_slice(&i.to_le_bytes());
            memory[4..12].fill(0);
        } else if let Some(Operand::IdRef(init)) = var.operands.get(1) {
            let bytes = run.bytes(*init);
            memory[..bytes.len()].copy_from_slice(&bytes);
        }
        run.memory.insert(result, memory);
        run.pointers.insert(result, (result, 0, pointee));
    }
    let label = |block: &crate::spirv_module::Block| block.label.as_ref().unwrap().result_id.unwrap();
    let mut at = 0;
    let mut from = 0;
    'blocks: loop {
        for inst in &entry.blocks[at].instructions {
            let target = match inst.class.opcode {
                Op::Return => break 'blocks,
                Op::Branch => id(&inst.operands[0]),
                Op::BranchConditional => {
                    id(&inst.operands[if run.number(id(&inst.operands[0])) != 0 { 1 } else { 2 }])
                }
                Op::Variable => continue,
                Op::Phi => {
                    let pair = inst.operands.chunks(2).find(|pair| id(&pair[1]) == from).unwrap();
                    let value = run.bytes(id(&pair[0]));
                    run.values.insert(inst.result_id.unwrap(), value);
                    continue;
                }
                _ => {
                    run.step(inst);
                    continue;
                }
            };
            from = label(&entry.blocks[at]);
            at = entry.blocks.iter().position(|block| label(block) == target).unwrap();
            continue 'blocks;
        }
        panic!("block without a terminator");
    }
    let mut buffers = vec![Vec::new(); 8];
    for (&var, memory) in &run.memory {
        if let Some(b) = binding(m, var) {
            buffers[b as usize] = memory.clone();
        }
    }
    let touched = run
        .touched
        .iter()
        .filter_map(|&(var, at, len)| Some((binding(m, var)?, at, len)))
        .collect();
    (buffers, touched)
}

/// The bytes of buffer `buffer` that thread `i` reads (flipping one changes what ends up in memory)
/// or writes (ends up the same whatever was there). Every access to the buffer must be a word or
/// part of one that holds a byte of `member`.
fn buffer_bytes(m: &Module, op: Op, buffer: u32, i: u64, member: std::ops::Range<u64>) -> Vec<u64> {
    let pattern = |b: u32, k: usize| (k * 37 + 11 + b as usize * 101) as u8;
    let (base, touched) = run_thread(m, i, &pattern);
    let bytes: Vec<usize> = if op == Op::Load {
        (0..256)
            .filter(|&k| {
                let flip = |b: u32, at: usize| pattern(b, at) ^ if (b, at) == (buffer, k) { 0x5a } else { 0 };
                let mut after = run_thread(m, i, &flip).0;
                if after[buffer as usize][k] == flip(buffer, k) {
                    after[buffer as usize][k] = base[buffer as usize][k];
                }
                after != base
            })
            .collect()
    } else {
        let filled = |with: u8| run_thread(m, i, &|b, k| if b == buffer { with } else { pattern(b, k) }).0;
        let (zeros, ones) = (filled(0), filled(0xff));
        (0..256).filter(|&k| zeros[buffer as usize][k] == ones[buffer as usize][k]).collect()
    };
    for (b, at, len) in touched {
        if b == buffer {
            assert!(
                member.clone().any(|k| k as usize / 4 >= at / 4 && k as usize / 4 <= (at + len - 1) / 4),
                "buffer{b}: the word at byte {at} holds no byte of {member:?}"
            );
        }
    }
    bytes.into_iter().map(|k| k as u64).collect()
}

macro_rules! packed_fixture {
    ($name:literal) => {
        include_str!(concat!("../../../tests/fixtures/packed/", $name, ".ll"))
    };
}

/// (name, source, thread, place, op, first byte, byte count): every offset is the LLVM layout of the
/// packed type, worked out by hand. `a` is buffer0, `out` is buffer2.
#[test]
fn packed_members_are_read_and_written_at_their_byte_offsets() {
    let (load, store) = (Op::Load, Op::Store);
    let cases = [
        // <{ i8, i32, i16 }> [3].1: 3*7+1
        ("w0011", include_str!("../../../tests/fixtures/w0011.ll"), 0, "buffer0", load, 22, 4),
        // <{ i8, i32, i16 }> [19&15].1: 3*7+1
        ("g0001", packed_fixture!("g0001"), 19, "buffer0", load, 22, 4),
        // <{ i16, <4 x i8>, i8 }> [3].1: 3*7+2
        ("g0002", packed_fixture!("g0002"), 19, "buffer0", load, 23, 4),
        // { i32, <{ i8, i32 }>, i32 } [19&7].2: 3*16+12
        ("g0003", packed_fixture!("g0003"), 19, "buffer0", load, 60, 4),
        // <{ i8, [3 x i16], i8 }> [3].1[19%3]: 3*8+1+2
        ("g0004", packed_fixture!("g0004"), 19, "buffer0", load, 27, 2),
        ("h2001", packed_fixture!("h2001"), 19, "buffer0", load, 138, 2),
        ("h2002", packed_fixture!("h2002"), 19, "buffer2", store, 11, 4),
        ("h2003", packed_fixture!("h2003"), 19, "buffer0", load, 116, 4),
        ("h2004", packed_fixture!("h2004"), 19, "buffer0", load, 28, 8),
        // <{ i8, { i8, i32 }, i8 }> [3].1.1: 3*10+1+4
        ("h2005", packed_fixture!("h2005"), 19, "buffer0", load, 35, 4),
        ("h2006", packed_fixture!("h2006"), 19, "buffer0", load, 24, 2),
        ("h2007", packed_fixture!("h2007"), 19, "buffer0", load, 60, 4),
        // whole <{ i8, i32 }> [19]
        ("h2008", packed_fixture!("h2008"), 19, "buffer0", load, 95, 5),
        ("h2009", packed_fixture!("h2009"), 19, "buffer2", store, 5, 5),
        ("h2010", packed_fixture!("h2010"), 19, "buffer0", load, 134, 4),
        // select between [i&15].1 and [(i>>4&15)+16].1 of <{ i8, i32 }>
        ("h2011 even", packed_fixture!("h2011"), 18, "buffer0", load, 11, 4),
        ("h2011 odd", packed_fixture!("h2011"), 19, "buffer0", load, 86, 4),
        ("h2012 from", packed_fixture!("h2012"), 19, "buffer0", load, 21, 7),
        ("h2012 to", packed_fixture!("h2012"), 19, "buffer2", store, 0, 7),
        ("h2013", packed_fixture!("h2013"), 19, "buffer0", load, 28, 8),
        ("h2014", packed_fixture!("h2014"), 19, "buffer0", load, 95, 5),
        // the copy goes to a packed local, which has to be bytes as well
        ("local copy from", packed_fixture!("local-copy"), 3, "buffer0", load, 21, 7),
        ("local copy to", packed_fixture!("local-copy"), 3, "Function", store, 0, 7),
        ("local copy out", packed_fixture!("local-copy-out"), 3, "buffer1", store, 21, 7),
        // getelementptr constant expression into a threadgroup table: 3*7+1
        ("constant gep", packed_fixture!("constant-gep"), 0, "Workgroup", store, 22, 4),
        ("constant store", packed_fixture!("constant-store"), 3, "buffer1", store, 21, 7),
    ];
    for (name, ll, i, place, op, first, count) in cases {
        let m = translate(ll);
        let member = first..first + count;
        // this one reads 8 bytes of which only the upper half reaches memory
        let used = if name == "h2013" { first + 4..first + count } else { member.clone() };
        let found = match place.strip_prefix("buffer") {
            Some(buffer) => buffer_bytes(&m, op, buffer.parse().unwrap(), i, member),
            None => byte_offsets(&m, op, place, i),
        };
        let expected = if place.starts_with("buffer") { used } else { first..first + count };
        assert_eq!(found, expected.collect::<Vec<_>>(), "{name}");
    }
}

#[test]
fn packed_member_pointer_keeps_its_offset_in_an_inlined_helper() {
    let m = translate(packed_fixture!("helper"));
    let mut expected: Vec<u64> = (3 * 7 + 1..3 * 7 + 5).collect();
    assert_eq!(byte_offsets(&m, Op::Load, "Workgroup", 3), expected);
    expected = (3 * 7..4 * 7).collect();
    assert_eq!(byte_offsets(&m, Op::Store, "Workgroup", 3), expected);
}

#[test]
fn packed_record_from_a_constant_table_is_copied_member_by_member() {
    // { uchar 1, uint 100, ushort 2 } and so on, packed: members at bytes 0, 1 and 5 of 7
    let m = translate(packed_fixture!("constant-table-copy"));
    for i in 0..8u64 {
        let k = (i % 4) as u32;
        let mut expected = vec![2 * k as u8 + 1];
        expected.extend((100 * (k + 1)).to_le_bytes());
        expected.extend((2 * k as u16 + 2).to_le_bytes());
        let (buffers, _) = run_thread(&m, i, &|_, _| 0xaa);
        assert_eq!(buffers[1][..7], expected, "thread {i}");
        assert_eq!(buffers[1][7..16], [0xaa; 9], "thread {i}");
    }
}

#[test]
fn a_step_off_a_chosen_member_pointer_counts_bytes() {
    // &a[0].m1 or &b[0].m1 of { i32, i32, i32 }, stepped three i32: bytes 16..20, of a for thread 1
    let m = translate(include_str!("../../../tests/fixtures/pointers/member-step-select.ll"));
    assert_eq!(buffer_bytes(&m, Op::Load, 0, 1, 12..52), [16, 17, 18, 19]);
}

#[test]
fn a_member_of_a_merged_record_is_at_its_byte_offset() {
    // phi(&a[0], &b[0]) of { float, i16 }, then the i16: four bytes in, not one i16 in
    let spv = crate::translate_sanitized_native(
        include_str!("../../../tests/fixtures/pointers/member-of-merged-record.ll"), Stage::Kernel, std::path::Path::new(""),
    ).expect("translate");
    let m = load_bytes(&spv).expect("load spv");
    let stepped = m.all_inst_iter().any(|i| matches!(i.class.opcode, Op::PtrAccessChain | Op::ConvertPtrToU));
    let member = m.all_inst_iter().any(|i| i.class.opcode == Op::InBoundsAccessChain && i.operands.len() == 2);
    assert!(member && !stepped, "the i16 is reached as a member, not as one i16 element along");
}

const LOCAL_GAPS: &str = r#"
%R = type { [5 x i8], i32, [3 x i16] }
define void @k(i32 %i) {
entry:
  %x = alloca [4 x %R], align 4
  %t = alloca [3 x i8], align 1
  %u = alloca [3 x i8], align 1
  %slot = getelementptr [3 x i8], ptr %t, i64 0, i64 0
  %j = and i32 %i, 3
  %a = getelementptr [4 x %R], ptr %x, i64 0, i32 %j, i32 0, i64 5
  %b = getelementptr [4 x %R], ptr %x, i64 0, i32 2, i32 0, i64 5
  %tail = getelementptr [4 x %R], ptr %x, i64 0, i32 %j, i32 2, i64 3
  %v = load i16, ptr %tail
  store i16 %v, ptr %tail
  %src = getelementptr [4 x %R], ptr %x, i64 0, i32 %j, i32 1
  %dst = getelementptr [4 x %R], ptr %x, i64 0, i32 2, i32 1
  %word = load i32, ptr %src
  call void @llvm.memcpy.p0.p0.i64(ptr %slot, ptr %a, i64 3, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %u, ptr %slot, i64 3, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %u, i64 3, i1 false)
  store i32 %word, ptr %dst
  ret void
}
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
"#;

#[test]
fn local_padding_copies_leave_only_the_live_member() {
    let m = load_bytes(&super::super::emit_vulkan_spirv(LOCAL_GAPS).unwrap()).unwrap();
    let defs = defs(&m);
    let ops: Vec<_> = m.all_inst_iter()
        .filter(|i| matches!(i.class.opcode, Op::Load | Op::Store | Op::CopyMemory)).collect();
    assert_eq!(ops.len(), 2);
    assert_eq!(local_indices(&defs, &ops[0].operands[0], 3), [3, 1]);
    assert_eq!(local_indices(&defs, &ops[1].operands[0], 3), [2, 1]);
    assert_eq!(id(&ops[1].operands[1]), ops[0].result_id.unwrap());
    translate_valid(include_str!("../../../tests/fixtures/padding/k05.ll"));
}

#[test]
fn local_padding_must_cover_both_ranges_and_never_escape() {
    for ll in [
        LOCAL_GAPS.replacen("i64 5", "i64 4", 1),
        LOCAL_GAPS.replacen("i64 3, i1 false", "i64 4, i1 false", 1),
        LOCAL_GAPS.replace("  ret void", "  %byte = load i8, ptr %slot\n  ret void"),
        LOCAL_GAPS.replace("  ret void", "  store i16 %v, ptr %dst\n  ret void"),
        LOCAL_GAPS.replacen("i1 false", "i1 true", 1),
    ] {
        assert!(super::super::emit_vulkan_spirv(&ll).is_err(), "{ll}");
    }
}

#[test]
fn overlapping_padded_records_snapshot_only_live_fields() {
    let ll = r#"
%R = type { [5 x i8], i32, [3 x i16] }
define void @k() {
entry:
  %x = alloca [3 x %R], align 4
  %a = getelementptr [3 x %R], ptr %x, i64 0, i64 0
  %b = getelementptr [3 x %R], ptr %x, i64 0, i64 1
  %p = getelementptr [3 x %R], ptr %x, i64 0, i64 0, i32 0, i64 5
  %q = getelementptr [3 x %R], ptr %x, i64 0, i64 1, i32 0, i64 5
  call void @llvm.memmove.p0.p0.i64(ptr %q, ptr %p, i64 3, i1 false)
  call void @llvm.memmove.p0.p0.i64(ptr %b, ptr %a, i64 40, i1 false)
  ret void
}
declare void @llvm.memmove.p0.p0.i64(ptr, ptr, i64, i1)
"#;
    let fields: &[&[u64]] = &[&[0, 0], &[0, 1], &[0, 2], &[0, 3], &[0, 4], &[1], &[2, 0], &[2, 1], &[2, 2]];
    for from in [0u64, 1] {
        let body = if from == 0 { ll.to_string() } else { ll.replace("ptr %b, ptr %a", "ptr %a, ptr %b") };
        let m = load_bytes(&super::super::emit_vulkan_spirv(&body).unwrap()).unwrap();
        let defs = defs(&m);
        let ops: Vec<_> = m.all_inst_iter()
            .filter(|i| matches!(i.class.opcode, Op::Load | Op::Store | Op::CopyMemory)).collect();
        assert_eq!(ops.len(), 4 * fields.len());
        let (loads, stores) = ops.split_at(2 * fields.len());
        for (i, (load, store)) in loads.iter().zip(stores).enumerate() {
            assert_eq!(load.class.opcode, Op::Load);
            assert_eq!(store.class.opcode, Op::Store);
            let value = defs[&id(&store.operands[1])];
            let value = if matches!(value.class.opcode, Op::Bitcast | Op::CopyObject) { id(&value.operands[0]) } else { value.result_id.unwrap() };
            assert_eq!(value, load.result_id.unwrap());
            for (op, row) in [(load, from), (store, 1 - from)] {
                let path = local_indices(&defs, &op.operands[0], 0);
                assert_eq!(path[0], row + (i / fields.len()) as u64);
                assert_eq!(&path[1..], fields[i % fields.len()]);
            }
        }
    }
    for bad in [ll.replace("i64 40", "i64 60"), ll.replace("i64 3, i1", "i64 4, i1")] {
        assert!(super::super::emit_vulkan_spirv(&bad).is_err());
    }
    translate_valid(include_str!("../../../tests/fixtures/padding/k33.ll"));
}

#[test]
fn swap_byte_backed_records_through_a_typed_temporary() {
    let (head, body) = BUFFER_TO_ARRAY.split_once("entry:").unwrap();
    let metadata = &body[body.find("!air.kernel").unwrap()..];
    let (header, signature) = head.split_once("define void").unwrap();
    let ll = format!(r#"{header}%Item = type {{ i32, [4 x i32], i32, [4 x i8] }}
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1)
define void{signature}entry:
  %loc = alloca [6 x %Item], align 4
  %tmp = alloca %Item, align 4
  call void @llvm.memcpy.p0.p1.i64(ptr %loc, ptr addrspace(1) %a, i64 168, i1 false)
  %j = and i32 %i, 3
  %p = getelementptr [6 x %Item], ptr %loc, i64 0, i32 %j
  %q = getelementptr [6 x %Item], ptr %loc, i64 0, i64 5
  call void @llvm.memcpy.p0.p0.i64(ptr %tmp, ptr %p, i64 28, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %p, ptr %q, i64 28, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %q, ptr %tmp, i64 28, i1 false)
  %last = getelementptr [6 x %Item], ptr %loc, i64 0, i64 5, i32 3, i64 3
  %byte = load i8, ptr %last
  %next = add i8 %byte, 1
  store i8 %next, ptr %last
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %out, ptr %loc, i64 168, i1 false)
  ret void
}}
{metadata}"#);
    let m = translate_valid(&ll);
    for i in [0usize, 3] {
        let (buffers, _) = run_thread(&m, i as u64, &|b, n| (n + b as usize * 17) as u8);
        let mut expected = buffers[0][..168].to_vec();
        for byte in 0..28 {
            expected.swap(i * 28 + byte, 140 + byte);
        }
        expected[167] += 1;
        assert_eq!(&buffers[2][..168], expected);
    }
    translate_valid(include_str!("../../../tests/fixtures/padding/swap08.ll"));
}

/// `gep [8 x i8], row, 0, 7` on a row of a `char m[2][8]` is byte 15: the row's offset must not be added a second time
/// when the two GEPs are composed (the store went to byte 23, past the array).
#[test]
fn an_array_step_from_a_row_of_bytes_counts_the_row_once() {
    let ll = r#"
target triple = "spirv-unknown-vulkan1.2"
define void @k(ptr addrspace(1) %out) {
entry:
  %m = alloca [2 x [8 x i8]], align 1
  %row = getelementptr inbounds [2 x [8 x i8]], ptr %m, i64 0, i64 1
  %x = getelementptr inbounds [8 x i8], ptr %row, i64 0, i64 7
  store i8 5, ptr %x, align 1
  %y = getelementptr inbounds [2 x [8 x i8]], ptr %m, i64 0, i64 1, i64 7
  %v = load i8, ptr %y, align 1
  store i8 %v, ptr addrspace(1) %out, align 1
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"out"}
"#;
    let m = translate_valid(ll);
    let d = defs(&m);
    let locals: BTreeSet<Vec<Option<u32>>> = m
        .all_inst_iter()
        .filter(|i| matches!(i.class.opcode, Op::AccessChain | Op::InBoundsAccessChain))
        .filter(|i| d.get(&id(&i.operands[0])).is_some_and(|base| base.class.opcode == Op::Variable
            && base.operands.first() == Some(&Operand::StorageClass(StorageClass::Function))))
        .map(|i| i.operands[1..].iter().map(|index| constant(&d, id(index))).collect())
        .collect();
    assert_eq!(locals.len(), 1, "the store and the load name one place: {locals:?}");
}

#[test]
fn a_chained_step_into_threadgroup_words_counts_the_offset_of_its_pointer_once() {
    let ll = r#"
target triple = "spirv-unknown-vulkan1.2"
@w = internal addrspace(3) global [128 x i32] undef, align 4

define half @k(i32 %i) {
entry:
  %n = zext i32 %i to i64
  %m = mul i64 %n, 5
  %p = getelementptr inbounds half, ptr addrspace(3) getelementptr inbounds (half, ptr addrspace(3) @w, i64 3), i64 %n
  %q = getelementptr inbounds half, ptr addrspace(3) %p, i64 %m
  %v = load half, ptr addrspace(3) %q, align 2
  ret half %v
}
"#;
    let m = load_bytes(super::super::emit_vulkan_spirv(ll).expect("emit")).unwrap();
    let defs = defs(&m);
    let load = m.all_inst_iter().filter(|op| op.class.opcode == Op::Load).last().unwrap();
    let chain = defs[&id(&load.operands[0])];
    assert_eq!(chain.class.opcode, Op::InBoundsAccessChain);
    for i in 0..8 {
        assert_eq!(eval(&defs, id(chain.operands.last().unwrap()), i), (3 + i + 5 * i) / 2, "thread {i}");
    }
}

#[test]
fn a_narrow_store_behind_a_constant_step_locks_words_only_as_the_last_way() {
    let kernel = |count: &str| format!(r#"
target triple = "spirv-unknown-vulkan1.2"
@w = internal addrspace(3) global [512 x i32] undef, align 4
define void @k(i32 %n, ptr addrspace(1) %o) {{
entry:
  %i = zext i32 %n to i64
  %p = getelementptr inbounds half, ptr addrspace(3) getelementptr inbounds (half, ptr addrspace(3) @w, i64 3), i64 %i
  store half 1.0, ptr addrspace(3) %p, align 2
{count}  %q = getelementptr inbounds i32, ptr addrspace(3) @w, i64 %i
  %v = load i32, ptr addrspace(3) %q, align 4
  %r = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %i
  store i32 %v, ptr addrspace(1) %r, align 4
  ret void
}}
declare i32 @air.atomic.local.add.u.i32(ptr addrspace(3) nocapture, i32, i32, i32, i1)
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.thread_index_in_threadgroup", !"air.arg_type_name", !"uint", !"air.arg_name", !"n"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
"#);
    // an atomic word on the same variable leaves no way with 16 bit elements
    let atomic = "  %old = tail call i32 @air.atomic.local.add.u.i32(ptr addrspace(3) nocapture getelementptr inbounds (i32, ptr addrspace(3) @w, i64 100), i32 1, i32 0, i32 1, i1 true)\n";
    let translate = |ir: &str| crate::translate_sanitized_native(ir, Stage::Kernel, std::path::Path::new(""));
    let locks = |spv: Vec<u8>| load_bytes(&spv).unwrap().all_inst_iter().filter(|i| matches!(i.class.opcode, Op::AtomicAnd | Op::AtomicOr)).count();
    assert_eq!(locks(translate(&kernel("")).expect("16 bit elements")), 0);
    let ll = kernel(atomic);
    let refused = translate(&ll);
    assert!(refused.as_ref().is_err_and(|error| error.contains("narrow store into threadgroup words")), "{refused:?}");
    assert_eq!(locks(crate::numbered_pointer_retry(&ll, refused, translate).expect("words with locks")), 2);
}

#[test]
fn packed_record_pointer_names_its_first_scalar() {
    for ty in ["i16", "i32"] {
        let ll = format!(r#"
%R = type <{{ {ty}, i8, i32 }}>
define {ty} @k({ty} %v) {{
entry:
  %record = alloca %R, align 1
  store {ty} %v, ptr %record, align 1
  %result = load {ty}, ptr %record, align 1
  ret {ty} %result
}}
"#);
        let spv = crate::native::emit_vulkan_spirv(&ll).expect("packed field");
        let module = load_bytes(&spv).unwrap();
        let defs = defs(&module);
        for op in [Op::Store, Op::Load] {
            let inst = module.all_inst_iter().find(|i| i.class.opcode == op).unwrap();
            let chain = defs[&id(&inst.operands[0])];
            assert_eq!(chain.class.opcode, Op::InBoundsAccessChain);
            assert_eq!(constant(&defs, id(chain.operands.last().unwrap())), Some(0));
        }
    }
}

#[test]
fn a_constant_element_is_no_member_number() {
    // a[1].w and a[0].w of { [3 x float] a, b, c, d; float w }: member 1 is an array too, so [1, 4] also reads as a path into it
    for (elements, paths) in [(&[1][..], vec![vec![0, 1, 4]]), (&[1, 0], vec![vec![0, 1, 4], vec![0, 0, 4]])] {
        let mut body = String::new();
        for (n, at) in elements.iter().enumerate() {
            body += &format!("  %w{n} = getelementptr inbounds %S, ptr addrspace(1) %a, i64 {at}, i32 4\n  %v{n} = load float, ptr addrspace(1) %w{n}, align 4\n");
            body += &format!("  %o{n} = getelementptr inbounds float, ptr addrspace(1) %o, i64 {n}\n  store float %v{n}, ptr addrspace(1) %o{n}, align 4\n");
        }
        let m = translate_valid(&format!(
            r#"
%S = type {{ [3 x float], [3 x float], [3 x float], [3 x float], float }}

define void @k(ptr addrspace(1) noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) noundef "air-buffer-no-alias" %o) {{
entry:
{body}  ret void
}}

!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.struct_type_info", !5, !"air.arg_type_size", i32 52, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"S", !"air.arg_name", !"a"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"o"}}
!5 = !{{i32 0, i32 12, i32 0, !"packed_float3", !"a", i32 12, i32 12, i32 0, !"packed_float3", !"b", i32 24, i32 12, i32 0, !"packed_float3", !"c", i32 36, i32 12, i32 0, !"packed_float3", !"d", i32 48, i32 4, i32 0, !"float", !"w"}}
"#
        ));
        let defs = defs(&m);
        let read: Vec<Vec<u32>> = m
            .all_inst_iter()
            .filter(|i| i.class.opcode == Op::Load)
            .filter_map(|i| defs.get(&id(&i.operands[0])))
            .filter(|c| matches!(c.class.opcode, Op::AccessChain | Op::InBoundsAccessChain))
            .map(|c| c.operands[1..].iter().filter_map(|o| constant(&defs, id(o))).collect())
            .collect();
        assert_eq!(read, paths);
    }
}

#[test]
fn a_packed_member_behind_a_pointer_in_a_buffer_keeps_its_alignment() {
    // g.a[1].u: the i32 at 22 bytes; g.b[1]: an ordinary i32
    let m = translate(
        r#"
%A = type <{ i8, i16, i32, i64, i16, [2 x i8] }>
%G = type { ptr addrspace(1), ptr addrspace(1) }

define void @k(ptr addrspace(2) noundef readonly "air-buffer-no-alias" %g, ptr addrspace(1) noundef "air-buffer-no-alias" %o) {
entry:
  %ga = getelementptr inbounds %G, ptr addrspace(2) %g, i64 0, i32 0
  %a = load ptr addrspace(1), ptr addrspace(2) %ga, align 8
  %gb = getelementptr inbounds %G, ptr addrspace(2) %g, i64 0, i32 1
  %b = load ptr addrspace(1), ptr addrspace(2) %gb, align 8
  %pu = getelementptr inbounds %A, ptr addrspace(1) %a, i64 1, i32 2
  %u = load i32, ptr addrspace(1) %pu, align 1
  %pv = getelementptr inbounds i32, ptr addrspace(1) %b, i64 1
  %v = load i32, ptr addrspace(1) %pv, align 4
  %r = add i32 %u, %v
  store i32 %r, ptr addrspace(1) %o, align 4
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 16, !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !5, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"G", !"air.arg_name", !"g"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!5 = !{i32 0, i32 8, i32 0, !"A", !"a", !"air.indirect_argument", !6, i32 8, i32 8, i32 0, !"uint", !"b", !"air.indirect_argument", !8}
!6 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.struct_type_info", !7, !"air.arg_type_size", i32 19, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"A", !"air.arg_name", !"a"}
!7 = !{i32 0, i32 1, i32 0, !"uchar", !"t", i32 1, i32 2, i32 0, !"ushort", !"h", i32 3, i32 4, i32 0, !"uint", !"u", i32 7, i32 8, i32 0, !"ulong", !"l", i32 15, i32 2, i32 0, !"ushort", !"g", i32 17, i32 1, i32 2, !"uchar", !"e"}
!8 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
"#,
    );
    let defs = defs(&m);
    let mut aligns: Vec<u32> = m
        .all_inst_iter()
        .filter(|i| i.class.opcode == Op::Load)
        .filter(|i| {
            let pointer = defs[&defs[&id(&i.operands[0])].result_type.unwrap()];
            pointer.operands[0] == Operand::StorageClass(StorageClass::PhysicalStorageBuffer)
        })
        .map(|i| match i.operands[2] {
            Operand::LiteralBit32(a) => a,
            ref other => panic!("{other:?}"),
        })
        .collect();
    aligns.sort();
    assert_eq!(aligns, [2, 4]);
}

#[test]
fn an_element_of_an_element_pointer_is_no_member_number() {
    // unoptimised: p = a + 1 in a slot; p[1].w is a[2].w, and q = p + 1, q->d[1] is a[2].d[1]
    let m = translate_valid(
        r#"
%S = type { [3 x float], [3 x float], [3 x float], [3 x float], float }

define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %a, ptr addrspace(1) noundef "air-buffer-no-alias" %o) {
entry:
  %slot = alloca ptr addrspace(1), align 8
  %p = getelementptr inbounds %S, ptr addrspace(1) %a, i64 1
  store ptr addrspace(1) %p, ptr %slot, align 8
  %p1 = load ptr addrspace(1), ptr %slot, align 8
  %e = getelementptr inbounds %S, ptr addrspace(1) %p1, i64 1
  %w = getelementptr inbounds %S, ptr addrspace(1) %e, i32 0, i32 4
  %v = load float, ptr addrspace(1) %w, align 4
  store float %v, ptr addrspace(1) %o, align 4
  %p2 = load ptr addrspace(1), ptr %slot, align 8
  %q = getelementptr inbounds %S, ptr addrspace(1) %p2, i64 1
  %d = getelementptr inbounds %S, ptr addrspace(1) %q, i32 0, i32 3
  %d1 = getelementptr inbounds [3 x float], ptr addrspace(1) %d, i64 0, i64 1
  %u = load float, ptr addrspace(1) %d1, align 4
  %o1 = getelementptr inbounds float, ptr addrspace(1) %o, i64 1
  store float %u, ptr addrspace(1) %o1, align 4
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.struct_type_info", !5, !"air.arg_type_size", i32 52, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"S", !"air.arg_name", !"a"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"o"}
!5 = !{i32 0, i32 12, i32 0, !"packed_float3", !"a", i32 12, i32 12, i32 0, !"packed_float3", !"b", i32 24, i32 12, i32 0, !"packed_float3", !"c", i32 36, i32 12, i32 0, !"packed_float3", !"d", i32 48, i32 4, i32 0, !"float", !"w"}
"#,
    );
    let defs = defs(&m);
    let read: Vec<Vec<u32>> = m
        .all_inst_iter()
        .filter(|i| i.class.opcode == Op::Load)
        .filter_map(|i| defs.get(&id(&i.operands[0])))
        .filter(|c| matches!(c.class.opcode, Op::AccessChain | Op::InBoundsAccessChain))
        .map(|c| c.operands[1..].iter().filter_map(|o| constant(&defs, id(o))).collect())
        .collect();
    assert_eq!(read, [vec![0, 2, 4], vec![0, 2, 3, 1]]);
}

/// `body` as kernel k(a, o): `a` is an array of %S with the members of `layout`, `o` words to write.
fn kernel_over(record: &str, layout: &str, size: u32, align: u32, body: &str) -> String {
    format!(
        r#"
%S = type {record}

define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %a, ptr addrspace(1) noundef "air-buffer-no-alias" %o) {{
entry:
{body}
  ret void
}}

declare void @llvm.memcpy.p1.p1.i64(ptr addrspace(1), ptr addrspace(1), i64, i1)

!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.struct_type_info", !5, !"air.arg_type_size", i32 {size}, !"air.arg_type_align_size", i32 {align}, !"air.arg_type_name", !"S", !"air.arg_name", !"a"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
!5 = !{{{layout}}}
"#
    )
}

/// The constant indices of every loaded access chain.
fn loaded_paths(m: &Module) -> Vec<Vec<u32>> {
    let defs = defs(m);
    m.all_inst_iter()
        .filter(|i| i.class.opcode == Op::Load)
        .filter_map(|i| defs.get(&id(&i.operands[0])))
        .filter(|c| matches!(c.class.opcode, Op::AccessChain | Op::InBoundsAccessChain))
        .map(|c| c.operands[1..].iter().filter_map(|o| constant(&defs, id(o))).collect())
        .collect()
}

#[test]
fn a_gap_made_by_alignment_is_no_member_of_the_record() {
    // y and w have the same type: a wrong number goes unnoticed. Member 4 of element 4 and of element 0.
    let body = |element: u32| {
        format!(
            "  %w = getelementptr inbounds %S, ptr addrspace(1) %a, i64 {element}, i32 4
  %v = load i32, ptr addrspace(1) %w, align 4
  store i32 %v, ptr addrspace(1) %o, align 4"
        )
    };
    let layout = r#"i32 0, i32 1, i32 3, !"uchar", !"p", i32 4, i32 4, i32 3, !"uint", !"arr", i32 16, i32 2, i32 4, !"ushort", !"dat", i32 24, i32 4, i32 0, !"int", !"y", i32 28, i32 4, i32 0, !"uint", !"w""#;
    for (element, path) in [(4, vec![0, 4, 4]), (0, vec![4])] {
        let m = translate_valid(&kernel_over(
            "{ [3 x i8], [3 x i32], [4 x i16], i32, i32 }", layout, 32, 4, &body(element),
        ));
        assert_eq!(loaded_paths(&m), [path]);
    }
}

#[test]
fn a_packed_record_takes_no_more_than_its_members() {
    // { uint, uchar } has the same offsets packed or not: 5 bytes against 8
    let m = translate(&kernel_over(
        "<{ i32, i8 }>",
        r#"i32 0, i32 4, i32 0, !"uint", !"u", i32 4, i32 1, i32 0, !"uchar", !"c""#,
        5,
        1,
        "  %p = getelementptr inbounds %S, ptr addrspace(1) %a, i64 3, i32 1
  %c = load i8, ptr addrspace(1) %p, align 1
  %v = zext i8 %c to i32
  store i32 %v, ptr addrspace(1) %o, align 4",
    ));
    assert_eq!(loaded_paths(&m), [vec![0, 3, 1]]);
    let strides: Vec<_> = m
        .annotations
        .iter()
        .filter(|a| a.operands.get(1) == Some(&Operand::Decoration(spirv::Decoration::ArrayStride)))
        .filter_map(|a| a.operands.get(2).cloned())
        .collect();
    assert!(strides.contains(&Operand::LiteralBit32(5)), "{strides:?}");
    assert!(!strides.contains(&Operand::LiteralBit32(8)), "{strides:?}");
}

#[test]
fn a_copy_of_a_packed_record_says_how_its_members_lie() {
    let kernel = kernel_over(
        "<{ i8, i32, i16 }>",
        r#"i32 0, i32 1, i32 0, !"uchar", !"u", i32 1, i32 4, i32 0, !"uint", !"v", i32 5, i32 2, i32 0, !"ushort", !"h""#,
        7,
        1,
        "  %sa = alloca ptr addrspace(1), align 8
  %so = alloca ptr addrspace(1), align 8
  store ptr addrspace(1) %a, ptr %sa, align 8
  store ptr addrspace(1) %o, ptr %so, align 8
  %pa = load ptr addrspace(1), ptr %sa, align 8
  %s = getelementptr inbounds %S, ptr addrspace(1) %pa, i64 2
  %po = load ptr addrspace(1), ptr %so, align 8
  %d = getelementptr inbounds %S, ptr addrspace(1) %po, i64 1
  call void @llvm.memcpy.p1.p1.i64(ptr addrspace(1) align 1 %d, ptr addrspace(1) align 1 %s, i64 7, i1 false)",
    );
    // the destination holds the same records
    let words = r#"!"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint""#;
    assert!(kernel.contains(words));
    let m = translate(&kernel.replace(
        words,
        r#"!"air.struct_type_info", !5, !"air.arg_type_size", i32 7, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"S""#,
    ));
    assert_eq!(buffer_accesses(&m, Op::Store), [(8, None), (32, Some(1)), (16, Some(1))]);
    assert!(buffer_accesses(&m, Op::Load).contains(&(16, Some(1))));
}

#[test]
fn a_row_of_records_is_no_record_of_the_first_row() {
    // rows[1][2].m0 against rows[0][1].m2[0]: with members of one type [1, 2, 0] walks to a float both ways
    let m = translate(&kernel_over(
        "{ float, float, [3 x float] }",
        r#"i32 0, i32 4, i32 0, !"float", !"a", i32 4, i32 4, i32 0, !"float", !"b", i32 8, i32 4, i32 3, !"float", !"t""#,
        20,
        4,
        "  %i = load i32, ptr addrspace(1) %o, align 4
  %n = and i32 %i, 1
  %x = zext i32 %n to i64
  %p = getelementptr inbounds [4 x %S], ptr addrspace(3) @rows, i64 %x
  %r = getelementptr inbounds [4 x %S], ptr addrspace(3) %p, i64 1
  %e = getelementptr inbounds [4 x %S], ptr addrspace(3) %r, i64 0, i64 2
  %m = getelementptr inbounds %S, ptr addrspace(3) %e, i32 0, i32 0
  %v = load float, ptr addrspace(3) %m, align 4
  store float %v, ptr addrspace(1) %o, align 4",
    ).replace("define void", "@rows = internal addrspace(3) global [3 x [4 x %S]] undef, align 4\n\ndefine void"));
    let defs = defs(&m);
    let load = m
        .all_inst_iter()
        .filter(|i| i.class.opcode == Op::Load)
        .find(|i| {
            let pointer = defs[&defs[&id(&i.operands[0])].result_type.unwrap()];
            pointer.operands[0] == Operand::StorageClass(StorageClass::Workgroup)
        })
        .unwrap();
    // row, record, member: nothing behind the member
    let chain = defs[&id(&load.operands[0])];
    assert_eq!(chain.operands.len(), 4, "{chain:?}");
    assert_eq!(constant(&defs, id(&chain.operands[2])), Some(2));
    assert_eq!(constant(&defs, id(&chain.operands[3])), Some(0));
}

/// The constant indices of every load from `storage`, chains on chains put together.
fn whole_paths(m: &Module, storage: StorageClass) -> Vec<Vec<u32>> {
    let defs = defs(m);
    let path = |mut at: Word| {
        let mut path: Vec<Option<u32>> = Vec::new();
        while matches!(defs[&at].class.opcode, Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::CopyObject) {
            let chain = defs[&at];
            let mut here: Vec<_> = chain.operands[1..].iter().map(|o| constant(&defs, id(o))).collect();
            if chain.class.opcode == Op::PtrAccessChain {
                let step = here.remove(0);
                let below = id(&chain.operands[0]);
                let under = defs[&below];
                assert!(matches!(under.class.opcode, Op::AccessChain | Op::InBoundsAccessChain), "{under:?}");
                let last = constant(&defs, id(under.operands.last().unwrap()));
                here.insert(0, Some(step.unwrap() + last.unwrap()));
                here.extend(path);
                path = under.operands[1..under.operands.len() - 1].iter().map(|o| constant(&defs, id(o))).chain(here).collect();
                at = id(&under.operands[0]);
                continue;
            }
            here.extend(path);
            path = here;
            at = id(&chain.operands[0]);
        }
        path.into_iter().map(|index| index.expect("a constant index")).collect()
    };
    m.all_inst_iter()
        .filter(|i| i.class.opcode == Op::Load)
        .filter(|i| {
            let pointer = defs[&defs[&id(&i.operands[0])].result_type.unwrap()];
            pointer.operands[0] == Operand::StorageClass(storage)
        })
        .map(|i| path(id(&i.operands[0])))
        .collect()
}

#[test]
fn a_row_of_a_buffer_of_records_counts_records() {
    // the metadata names the record, the instruction the row: rows[1][2] is record 6
    let m = translate_valid(&kernel_over(
        "{ [2 x float], [2 x float], [2 x float] }",
        r#"i32 0, i32 8, i32 0, !"packed_float2", !"a", i32 8, i32 8, i32 0, !"packed_float2", !"b", i32 16, i32 4, i32 2, !"float", !"t""#,
        24,
        4,
        "  %r = getelementptr inbounds [4 x %S], ptr addrspace(1) %a, i64 1, i64 2
  %r1 = bitcast ptr addrspace(1) %r to ptr addrspace(1)
  %v = load i32, ptr addrspace(1) %r1, align 4
  store i32 %v, ptr addrspace(1) %o, align 4
  %t = getelementptr inbounds [4 x %S], ptr addrspace(1) %a, i64 1, i64 2, i32 2, i64 0
  %t1 = bitcast ptr addrspace(1) %t to ptr addrspace(1)
  %w = load i32, ptr addrspace(1) %t1, align 4
  %o1 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %w, ptr addrspace(1) %o1, align 4",
    ));
    assert_eq!(whole_paths(&m, StorageClass::StorageBuffer), [vec![0, 6, 0, 0], vec![0, 6, 2, 0]]);
}

#[test]
fn a_threadgroup_record_after_a_step_keeps_its_rows() {
    // p = l + 1; p[1].m[1][2], where member 1 of the record is an array of what the other members are
    let kernel = kernel_over(
        "{ [3 x float], [3 x [3 x float]], [4 x float] }",
        r#"i32 0, i32 12, i32 0, !"packed_float3", !"a", i32 12, i32 12, i32 3, !"packed_float3", !"m", i32 48, i32 4, i32 4, !"float", !"t""#,
        64,
        4,
        "  %slot = alloca ptr addrspace(3), align 8
  %p = getelementptr inbounds %S, ptr addrspace(3) @l, i64 1
  store ptr addrspace(3) %p, ptr %slot, align 8
  %p1 = load ptr addrspace(3), ptr %slot, align 8
  %e = getelementptr inbounds %S, ptr addrspace(3) %p1, i64 1
  %m = getelementptr inbounds %S, ptr addrspace(3) %e, i32 0, i32 1
  %r = getelementptr inbounds [3 x [3 x float]], ptr addrspace(3) %m, i64 0, i64 1
  %f = getelementptr inbounds [3 x float], ptr addrspace(3) %r, i64 0, i64 2
  %v = load float, ptr addrspace(3) %f, align 4
  store float %v, ptr addrspace(1) %o, align 4",
    );
    let m = translate_valid(&kernel.replace("define void", "@l = internal addrspace(3) global [5 x %S] undef, align 4\n\ndefine void"));
    assert_eq!(whole_paths(&m, StorageClass::Workgroup), [[2, 1, 1, 2]]);
}

#[test]
fn a_helper_that_gets_an_element_and_the_array_steps_over_elements() {
    let kernel = kernel_over(
        "{ float, float, [3 x float] }",
        r#"i32 0, i32 4, i32 0, !"float", !"a", i32 4, i32 4, i32 0, !"float", !"b", i32 8, i32 4, i32 3, !"float", !"t""#,
        20,
        4,
        "  %v = call float @f(ptr addrspace(3) getelementptr inbounds ([7 x %S], ptr addrspace(3) @l, i64 0, i64 1))
  %w = call float @f(ptr addrspace(3) @l)
  %s = fadd float %v, %w
  store float %s, ptr addrspace(1) %o, align 4",
    );
    let global = "@l = internal addrspace(3) global [7 x %S] undef, align 4\n\n";
    // t[0] makes the path [2, 2, 0], which also reads as t[2] of the first record with a zero too many
    for lane in [0, 1] {
        let helper = format!(
            "define internal float @f(ptr addrspace(3) %p) noinline {{
entry:
  %slot = alloca ptr addrspace(3), align 8
  store ptr addrspace(3) %p, ptr %slot, align 8
  %p1 = load ptr addrspace(3), ptr %slot, align 8
  %e = getelementptr inbounds %S, ptr addrspace(3) %p1, i64 2
  %t = getelementptr inbounds %S, ptr addrspace(3) %e, i32 0, i32 2
  %q = getelementptr inbounds [3 x float], ptr addrspace(3) %t, i64 0, i64 {lane}
  %r = load float, ptr addrspace(3) %q, align 4
  ret float %r
}}
"
        );
        let first = kernel.replace("define void", &format!("{global}{helper}\ndefine void"));
        let last = kernel
            .replace("define void", &format!("{global}define void"))
            .replace("\n}\n", &format!("\n}}\n\n{helper}\n"));
        for (order, text) in [("helper first", first), ("kernel first", last)] {
            let mut paths = whole_paths(&translate_valid(&text), StorageClass::Workgroup);
            paths.sort();
            assert_eq!(paths, [[2, 2, lane], [3, 2, lane]], "{order}");
        }
    }
}

#[test]
fn a_helper_that_gets_an_element_of_a_program_table_steps_over_elements() {
    // Private and Function memory have no OpPtrAccessChain, and the inlined parameter is a copy of `&l[1]`
    let table = |n: u32| (0..n).map(|i| format!("%S {{ float {i}.0, float 1.0, [3 x float] [float 2.0, float 3.0, float 4.0] }}")).collect::<Vec<_>>().join(", ");
    let kernel = kernel_over(
        "{ float, float, [3 x float] }",
        r#"i32 0, i32 4, i32 0, !"float", !"a", i32 4, i32 4, i32 0, !"float", !"b", i32 8, i32 4, i32 3, !"float", !"t""#,
        20,
        4,
        "  %i = load i32, ptr addrspace(1) %o, align 4
  %x = zext i32 %i to i64
  %e = getelementptr inbounds [7 x %S], ptr addrspace(2) @l, i64 0, i64 %x
  %v = call float @f(ptr addrspace(2) %e)
  %w = call float @f(ptr addrspace(2) @l)
  %s = fadd float %v, %w
  store float %s, ptr addrspace(1) %o, align 4",
    );
    let m = translate_valid(&kernel.replace(
        "define void",
        &format!(
            "@l = internal addrspace(2) constant [7 x %S] [{}], align 4

define internal float @f(ptr addrspace(2) %p) noinline {{
entry:
  %slot = alloca ptr addrspace(2), align 8
  store ptr addrspace(2) %p, ptr %slot, align 8
  %p1 = load ptr addrspace(2), ptr %slot, align 8
  %e = getelementptr inbounds %S, ptr addrspace(2) %p1, i64 2
  %t = getelementptr inbounds %S, ptr addrspace(2) %e, i32 0, i32 2
  %q = getelementptr inbounds [3 x float], ptr addrspace(2) %t, i64 0, i64 0
  %r = load float, ptr addrspace(2) %q, align 4
  ret float %r
}}

define void",
            table(7)
        ),
    ));
    let defs = defs(&m);
    let mut constant_paths = 0;
    for load in m.all_inst_iter().filter(|i| i.class.opcode == Op::Load) {
        let chain = defs[&id(&load.operands[0])];
        if !matches!(chain.class.opcode, Op::AccessChain | Op::InBoundsAccessChain) || chain.operands.len() != 4 {
            continue;
        }
        let path: Vec<_> = chain.operands[1..].iter().map(|o| constant(&defs, id(o))).collect();
        assert_eq!(path[1..], [Some(2), Some(0)], "t[0] of an element");
        assert!(matches!(path[0], None | Some(2)), "{path:?}");
        constant_paths += usize::from(path[0] == Some(2));
    }
    assert_eq!(constant_paths, 1);
}

#[test]
fn a_record_that_is_read_as_bytes_only_is_a_buffer_of_words() {
    // byte 23 lies in the gap behind the third lane of v[2]
    let m = translate_valid(&kernel_over(
        "{ [6 x <3 x half>], i32, i8 }",
        r#"i32 0, i32 8, i32 6, !"half3", !"v", i32 48, i32 4, i32 0, !"uint", !"w", i32 52, i32 1, i32 0, !"uchar", !"t""#,
        56,
        8,
        "  %p = getelementptr inbounds i8, ptr addrspace(1) %a, i64 23
  %c = load i8, ptr addrspace(1) %p, align 1
  %v = zext i8 %c to i32
  store i32 %v, ptr addrspace(1) %o, align 4",
    ));
    assert_eq!(loaded_paths(&m), [vec![0, 5]]);
}

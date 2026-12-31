//! Whole record copies as the Metal compiler writes them; each of these was refused.
fn translates(ll: &str) {
    let tmp = std::path::Path::new("");
    let spv = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).expect("translate the record copy");
    crate::tools::spirv_val_bytes(&spv, tmp).expect("validate the record copy");
}

macro_rules! copies {
    ($($name:ident),*) => {$(
        #[test]
        fn $name() {
            translates(include_str!(concat!("../../../tests/fixtures/record_copies/", stringify!($name), ".ll")));
        }
    )*};
}

copies!(constant_to_thread, device_cast_copy, record_as_i64, padded_table, table_as_i64, words_to_bytes, tail_padding, split_record_bytes, from_padding_lane, constant_table_to_device, split_record_from_table);

/// A pointer to a variable cast to its first member steps inside that member: `[2 x i32], @g, 0, 1` is the second word
/// of the first record, not the second record or the second member.
#[test]
fn an_index_into_the_first_member_stays_in_it() {
    let translate = |source: &str, path: &str| {
        let ll = format!(r#"%R = type {{ [2 x i32], i32, i32 }}
@g = internal addrspace(3) global [3 x %R] undef, align 4
define void @k(ptr addrspace(1) %o) {{
entry:
  %p = getelementptr inbounds {source}, ptr addrspace(3) @g, {path}
  %d = load i32, ptr addrspace(3) %p, align 4
  store i32 %d, ptr addrspace(1) %o, align 4
  ret void
}}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
"#);
        crate::translate_native_no_retry_constructed_with_options(
            &ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
        )
    };
    let full = translate("[3 x %R]", "i64 0, i64 0, i32 0, i64 1").unwrap();
    assert_eq!(translate("[2 x i32]", "i64 0, i64 1").unwrap(), full);
    // twelve bytes in: the second loose word, which no index into the first member names
    assert!(translate("[2 x i32]", "i64 1, i64 1").is_err());
}

/// A helper that gets `&g[1]` writes `q->b[0]` to that record. The index list kept a leading zero that is no element
/// number, so its last zero was dropped and the store went to `g[0].b[1]`.
#[test]
fn a_helper_writes_the_threadgroup_record_it_was_given() {
    let translate = |store: &str| {
        let ll = format!(r#"%S = type {{ [5 x i32], [5 x i16], [3 x i8] }}
@g = internal addrspace(3) global [2 x %S] undef, align 4
define void @k(ptr addrspace(1) %o) {{
entry:
{store}
  %d = load i16, ptr addrspace(3) @g, align 2
  %e = zext i16 %d to i32
  store i32 %e, ptr addrspace(1) %o, align 4
  ret void
}}
define internal fastcc void @h(ptr addrspace(3) %q) #0 {{
  %p = getelementptr inbounds %S, ptr addrspace(3) %q, i64 0, i32 1, i64 0
  store i16 7, ptr addrspace(3) %p, align 4
  ret void
}}
attributes #0 = {{ noinline }}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
"#);
        crate::translate_native_no_retry_constructed_with_options(
            &ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
        ).unwrap()
    };
    let called = translate("  call fastcc void @h(ptr addrspace(3) getelementptr inbounds ([2 x %S], ptr addrspace(3) @g, i64 0, i64 1))");
    let written = translate("  %p = getelementptr inbounds [2 x %S], ptr addrspace(3) @g, i64 0, i64 1, i32 1, i64 0\n  store i16 7, ptr addrspace(3) %p, align 4");
    assert_eq!(called, written, "{}", crate::disassemble(&called).unwrap());
}

/// One helper gets a row of a program table and a place in a buffer. Its buffer view (words) made word 4 of the row
/// element 4 of the row's first member.
#[test]
fn a_helper_reads_a_table_row_by_its_members() {
    for ll in [
        include_str!("../../../tests/fixtures/record_copies/table_and_buffer_leaf.ll"),
        include_str!("../../../tests/fixtures/record_copies/table_and_buffer_call.ll"),
    ] {
        let spv = crate::translate_native_no_retry_constructed_with_options(
            ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
        ).unwrap();
        let asm = crate::disassemble(&spv).unwrap();
        let vector = asm.lines().find(|line| line.contains("OpTypeVector")).unwrap().split(' ').next().unwrap();
        assert!(asm.contains(&format!("OpLoad  {vector} ")), "the row's vector is not loaded as one: {asm}");
    }
}

/// `{[2 x <4 x i8>], <2 x i32>, ..}, 0, 0, 0, 9` is byte 9 of the record, a part of the second member: the variable
/// is read as an array of integers. It named element 9 of the first member's vector.
#[test]
fn a_constant_index_past_its_member_reads_the_record_by_byte() {
    for path in ["i32 0, i64 0, i64 9", "i32 2, i64 5"] {
        let ll = format!(r#"%M = type {{ [2 x <4 x i8>], <2 x i32>, [4 x i8], i32 }}
@g = internal addrspace(3) global [2 x %M] undef, align 8
define void @k(ptr addrspace(1) %o) {{
entry:
  %i = load i32, ptr addrspace(1) %o, align 4
  %x = zext i32 %i to i64
  %p = getelementptr inbounds [2 x %M], ptr addrspace(3) @g, i64 0, i64 %x, {path}
  %d = load i8, ptr addrspace(3) %p, align 1
  %e = zext i8 %d to i32
  store i32 %e, ptr addrspace(1) %o, align 4
  ret void
}}
"#);
        assert!(crate::native::emit_vulkan_spirv(&ll).unwrap_err().contains(crate::MEMBER_WALK));
        assert!(crate::native::byte_addressed_locals(&ll).unwrap().contains("global [48 x i8]"), "{path}");
    }
}

fn threadgroup_word(variable: &str, source: &str, path: &str) -> String {
    format!(r#"%E = type {{ i32 }}
%W = type {{ [4 x %E], [2 x i32] }}
%Y = type {{ i32, i32, [2 x i32] }}
%Z = type {{ [2 x i32], [2 x i32] }}
@g = internal addrspace(3) global {variable} undef, align 4
define void @k(ptr addrspace(1) %o) {{
entry:
  %i = load i32, ptr addrspace(1) %o, align 4
  %x = zext i32 %i to i64
  %p = getelementptr inbounds {source}, ptr addrspace(3) @g, {path}
  %d = load i32, ptr addrspace(3) %p, align 4
  store i32 %d, ptr addrspace(1) %o, align 4
  ret void
}}
"#)
}

/// `((threadgroup P *)t)->m0[c]` on records whose words are wrapped in a struct: the index is a word, not a record.
#[test]
fn an_index_over_wrapped_words_names_a_word() {
    let cast = crate::native::emit_vulkan_spirv(&threadgroup_word("[1 x %W]", "[4 x i32]", "i64 0, i64 %x")).unwrap();
    let asm = crate::disassemble(&cast).unwrap();
    let chain = asm.lines().find(|line| line.contains("InBoundsAccessChain") && line.split_whitespace().count() == 9)
        .unwrap_or_else(|| panic!("no chain with four indices: {asm}"));
    let word = chain.split_whitespace().nth(7).unwrap();
    assert!(!asm.contains(&format!("{word} = OpConstant")), "the run-time index is not the word's: {chain}");
}

/// `((threadgroup uint4 *)words)[x][1]` on an array of words: word 4 * x + 1.
#[test]
fn rows_over_an_array_of_words_step_by_the_row() {
    use super::{load_bytes, Op, Operand};
    let spv = crate::native::emit_vulkan_spirv(&threadgroup_word("[8 x i32]", "[2 x [4 x i32]]", "i64 0, i64 %x, i64 1")).unwrap();
    let m = load_bytes(&spv).unwrap();
    let def = |op: &Operand| m.all_inst_iter().find(|i| i.result_id.map(Operand::IdRef).as_ref() == Some(op)).unwrap();
    let number = |op: &Operand| match def(op).operands[..] { [Operand::LiteralBit32(n)] => Some(n), _ => None };
    let load = m.all_inst_iter().filter(|i| i.class.opcode == Op::Load).last().unwrap();
    let chain = def(&load.operands[0]);
    let (sum, scaled) = (def(&chain.operands[1]), def(&def(&chain.operands[1]).operands[1]));
    assert_eq!((chain.operands.len(), sum.class.opcode, number(&sum.operands[0])), (2, Op::IAdd, Some(1)));
    assert_eq!((scaled.class.opcode, number(&scaled.operands[1])), (Op::IMul, Some(4)));
}

/// Indices of one type walked through a variable of another reached another record or another member.
#[test]
fn an_index_path_of_another_type_does_not_name_another_place() {
    for (variable, source, path) in [
        ("[2 x %Y]", "[4 x i32]", "i64 0, i64 %x"),
        ("[2 x %Y]", "[4 x i32]", "i64 0, i64 3"),
        ("[2 x %Z]", "[2 x %Y]", "i64 0, i64 %x, i32 1"),
        ("[2 x %Y]", "[2 x %Z]", "i64 0, i64 %x, i32 1, i64 1"),
    ] {
        let ll = threadgroup_word(variable, source, path);
        assert!(crate::native::emit_vulkan_spirv(&ll).unwrap_err().contains("names another place"), "{source}");
        assert!(crate::native::byte_addressed_locals(&ll).unwrap().contains("global [8 x i32]"), "{source}");
    }
}

/// `p = &g[0][1]; p[i]` and `for (..) p += n` walk over the rows of `g[3][4]`, in threadgroup and thread memory: whole
/// rows go to the outer index. The last index alone read `g[0][1 + i]`, which SPIR-V keeps in row 0.
#[test]
fn a_walk_past_a_row_is_carried_into_the_next_row() {
    let kernel = |space: &str, body: &str| {
        let (global, local, at) = if space == "3" {
            ("@g = internal addrspace(3) global [3 x [4 x i32]] undef, align 4\n", "", "ptr addrspace(3) @g")
        } else {
            ("", "  %g = alloca [3 x [4 x i32]], align 4\n", "ptr %g")
        };
        let ptr = at.rsplit_once(' ').unwrap().0;
        format!(r#"{global}define void @k(ptr addrspace(1) %o, ptr addrspace(2) %c) {{
entry:
{local}  %i = load i32, ptr addrspace(2) %c, align 4
  %n = zext i32 %i to i64
  %w = getelementptr inbounds [3 x [4 x i32]], {at}, i64 0, i64 %n, i64 1
  store i32 7, {ptr} %w, align 4
{body}
}}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
!4 = !{{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}}
"#).replace("AT", at).replace("PTR", ptr)
    };
    let step = "  %p = getelementptr inbounds [3 x [4 x i32]], AT, i64 0, i64 0, i64 1
  %q = getelementptr inbounds i32, PTR %p, i64 %n
  %d = load i32, PTR %q, align 4
  store i32 %d, ptr addrspace(1) %o, align 4
  ret void";
    let walk = "  %p = getelementptr inbounds [3 x [4 x i32]], AT, i64 0, i64 0, i64 0
  br label %loop
loop:
  %q = phi PTR [ %p, %entry ], [ %r, %loop ]
  %s = phi i32 [ 0, %entry ], [ %t, %loop ]
  %j = phi i32 [ 0, %entry ], [ %l, %loop ]
  %d = load i32, PTR %q, align 4
  %t = add i32 %s, %d
  %r = getelementptr inbounds i32, PTR %q, i64 %n
  %l = add nuw nsw i32 %j, 1
  %e = icmp eq i32 %l, 5
  br i1 %e, label %done, label %loop
done:
  store i32 %t, ptr addrspace(1) %o, align 4
  ret void";
    for (space, body) in [("3", step), ("0", step), ("0", walk)] {
        let spv = crate::translate_native_no_retry_constructed_with_options(
            &kernel(space, body), crate::passes::Stage::Kernel, super::whole_workgroup_options(),
        ).unwrap();
        let asm = crate::disassemble(&spv).unwrap();
        assert!(asm.contains("OpShiftRightArithmetic"), "no row is carried in space {space}: {asm}");
        assert!(!asm.contains("OpPtrAccessChain"), "{asm}");
    }
    // A threadgroup pointer that a loop chooses has no index to carry: refused, then read as an array of integers.
    let error = crate::native::emit_vulkan_spirv(&kernel("3", walk)).unwrap_err();
    assert!(error.contains("memory step mismatch"), "{error}");
}

/// A threadgroup argument that the body reads as words keeps an array of words, whatever record the metadata names.
/// `[n x %W]` made word `1 + 3 * i` record `1 + 3 * i`.
#[test]
fn a_threadgroup_argument_read_as_words_is_words() {
    let ll = r#"%W = type { %A, %A, i32 }
%A = type { i32 }
define void @k(ptr addrspace(1) %o, ptr addrspace(2) %c, ptr addrspace(3) %t) {
entry:
  %i = load i32, ptr addrspace(2) %c, align 4
  %n = zext i32 %i to i64
  %w = getelementptr inbounds i32, ptr addrspace(3) %t, i64 %n
  store i32 7, ptr addrspace(3) %w, align 4
  %p = getelementptr inbounds %W, ptr addrspace(3) %t, i64 %n, i32 1, i32 0
  %d = load i32, ptr addrspace(3) %p, align 4
  store i32 %d, ptr addrspace(1) %o, align 4
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!4 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.struct_type_info", !6, !"air.arg_type_size", i32 12, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"W", !"air.arg_name", !"t"}
!6 = !{i32 0, i32 4, i32 0, !"uint", !"m0", i32 4, i32 4, i32 0, !"uint", !"m1", i32 8, i32 4, i32 0, !"uint", !"m2"}
"#;
    let spv = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).unwrap();
    let asm = crate::disassemble(&spv).unwrap();
    // 512 records of 12 bytes
    let length = asm.lines().find(|line| line.contains("OpConstant ") && line.ends_with(" 1536")).unwrap_or_else(|| panic!("{asm}"));
    let length = length.split(' ').next().unwrap();
    assert!(asm.lines().any(|line| line.contains("OpTypeArray") && line.ends_with(&format!(" {length}"))), "{asm}");
}

/// A record that starts with a vector is copied from `&k[i].v[0]`: 20 bytes from lane 0 are the record, not 20 lanes.
#[test]
fn a_record_copied_from_its_first_lane_is_read_by_member() {
    let ll = r#"%T = type { <4 x i8>, [5 x i8], i32, i16 }
define void @k(ptr addrspace(1) %o, ptr addrspace(2) %c) {
entry:
  %i = load i32, ptr addrspace(1) %o, align 4
  %n = zext i32 %i to i64
  %s = getelementptr inbounds %T, ptr addrspace(2) %c, i64 %n, i32 0, i64 0
  %d = getelementptr inbounds i8, ptr addrspace(1) %o, i64 20
  call void @llvm.memcpy.p1.p2.i64(ptr addrspace(1) align 4 %d, ptr addrspace(2) align 4 %s, i64 20, i1 false)
  ret void
}
declare void @llvm.memcpy.p1.p2.i64(ptr addrspace(1), ptr addrspace(2), i64, i1)
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"c"}
"#;
    let spv = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).unwrap();
    let asm = crate::disassemble(&spv).unwrap();
    // five words read by number; every lane of a record was a chain of block, record, member, lane
    assert!(!asm.lines().any(|line| line.contains("AccessChain") && line.split_whitespace().count() == 9), "{asm}");
}

/// Byte 3 of a row of a program table is its second member, not element 3 of the three bytes before it.
#[test]
fn a_constant_index_past_its_member_in_a_table_is_refused_and_read_by_number() {
    let ll = r#"%T = type { [3 x i8], i8, [5 x i8], i8 }
@t = internal addrspace(2) constant [2 x %T] [%T { [3 x i8] c"\01\02\03", i8 4, [5 x i8] c"\05\06\07\08\09", i8 10 }, %T { [3 x i8] c"\0B\0C\0D", i8 14, [5 x i8] c"\0F\10\11\12\13", i8 20 }], align 1
define void @k(ptr addrspace(1) %o) {
entry:
  %i = load i32, ptr addrspace(1) %o, align 4
  %x = zext i32 %i to i64
  %p = getelementptr inbounds [2 x %T], ptr addrspace(2) @t, i64 0, i64 %x, i32 0, i64 3
  %d = load i8, ptr addrspace(2) %p, align 1
  %e = zext i8 %d to i32
  store i32 %e, ptr addrspace(1) %o, align 4
  ret void
}
"#;
    let first = crate::native::emit_vulkan_spirv(ll);
    assert!(first.as_ref().unwrap_err().contains(crate::MEMBER_WALK));
    crate::numbered_pointer_retry(ll, first, crate::native::emit_vulkan_spirv).unwrap();
}

/// Bytes 6 to 11 of a record are saved in a byte array and put into another record. The array gets the record's type, so
/// the range moves to byte 6 of it, which all copies of the array have to know. One record is read by a run-time number
/// too: that kept the copies from it or into it as they were, and the others looked for the range at its new place.
#[test]
fn a_saved_range_is_read_where_it_was_put() {
    let copy = |to: &str, from: &str| format!("  call void @llvm.memcpy.p0.p0.i64(ptr align 2 {to}, ptr align 2 {from}, i64 6, i1 false)\n");
    let from_a_record_read_by_number = copy("%save", "%r6") + "  %f = getelementptr inbounds i8, ptr %r, i64 8\n" + &copy("%t6", "%save");
    let saved_again_and_into_a_record_read_by_number = copy("%save", "%r6") + &copy("%again", "%save") + &copy("%y6", "%save")
        + "  %f = getelementptr inbounds i8, ptr %y, i64 8\n" + &copy("%t6", "%again");
    for body in [from_a_record_read_by_number, saved_again_and_into_a_record_read_by_number] {
        reads_what_was_written(&format!(r#"%R = type {{ i16, i16, i16, [4 x i32] }}
define void @k(ptr addrspace(1) %o) {{
entry:
  %r = alloca %R, align 4
  %y = alloca %R, align 4
  %t = alloca [2 x %R], align 4
  %save = alloca [6 x i8], align 2
  %again = alloca [6 x i8], align 2
  %c = load i32, ptr addrspace(1) %o, align 4
  %r8 = getelementptr inbounds i8, ptr %r, i64 8
  store i32 %c, ptr %r8, align 4
  %r4 = getelementptr inbounds i8, ptr %r, i64 4
  store i16 1, ptr %r4, align 4
  %r6 = getelementptr inbounds i8, ptr %r, i64 6
  %y6 = getelementptr inbounds i8, ptr %y, i64 6
  %t6 = getelementptr inbounds i8, ptr %t, i64 30
{body}  %n = and i32 %c, 3
  %i = zext i32 %n to i64
  %e = getelementptr inbounds [4 x i32], ptr %f, i64 0, i64 %i
  %v = load i32, ptr %e, align 4
  %q = getelementptr inbounds [2 x %R], ptr %t, i64 0, i64 1, i32 3, i64 0
  %x = load i32, ptr %q, align 4
  %s = add i32 %x, %v
  store i32 %s, ptr addrspace(1) %o, align 4
  ret void
}}
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
"#));
    }
}

/// Every whole number that is read from a local variable at a constant place was written to that place.
fn reads_what_was_written(ll: &str) {
    use super::{load_bytes, HashMap, HashSet, Op, Operand, StorageClass};
    let spv = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).unwrap();
    crate::tools::spirv_val_bytes(&spv, std::path::Path::new("")).unwrap();
    let module = load_bytes(&spv).unwrap();
    let ids = |keep: &dyn Fn(&crate::spirv_module::Instruction) -> bool| -> HashSet<Operand> {
        module.all_inst_iter().filter(|i| keep(i)).filter_map(|i| i.result_id.map(Operand::IdRef)).collect()
    };
    let local = ids(&|i| i.class.opcode == Op::Variable && i.operands[0] == Operand::StorageClass(StorageClass::Function));
    let constant = ids(&|i| i.class.opcode == Op::Constant);
    let number = ids(&|i| i.class.opcode == Op::TypeInt && i.operands[0] == Operand::LiteralBit32(32));
    let places: HashMap<_, _> = module.all_inst_iter()
        .filter(|i| matches!(i.class.opcode, Op::AccessChain | Op::InBoundsAccessChain)
            && local.contains(&i.operands[0]) && i.operands[1..].iter().all(|index| constant.contains(index)))
        .filter_map(|i| Some((Operand::IdRef(i.result_id?), i.operands.clone()))).collect();
    let written: HashSet<_> = module.all_inst_iter().filter(|i| i.class.opcode == Op::Store).filter_map(|i| places.get(&i.operands[0])).collect();
    let read: Vec<_> = module.all_inst_iter()
        .filter(|i| i.class.opcode == Op::Load && i.result_type.is_some_and(|ty| number.contains(&Operand::IdRef(ty))))
        .filter_map(|i| places.get(&i.operands[0])).collect();
    assert!(!read.is_empty());
    assert!(read.iter().all(|place| written.contains(place)), "{}", crate::disassemble(&spv).unwrap());
}

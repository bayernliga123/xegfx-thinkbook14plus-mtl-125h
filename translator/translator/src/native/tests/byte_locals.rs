use crate::native::byte_addressed_locals;
use std::collections::HashSet;
use std::fs;

fn member_loop(local: bool, len: u32, end: u32) -> String {
    let (global, alloca, ptr, base) = if local {
        ("", "  %t = alloca [4 x %S], align 4\n", "ptr", "%t")
    } else {
        ("@t = internal addrspace(3) global [4 x %S] undef, align 4\n", "", "ptr addrspace(3)", "@t")
    };
    let gep = format!("getelementptr inbounds [4 x %S], {ptr} {base}, i64 0, i64 %row");
    let mut stores = String::new();
    for k in 0..4 {
        stores.push_str(&format!("  %p{k} = {gep}, i32 {}, i64 {}\n  store i32 {}, {ptr} %p{k}, align 4\n",
            k / len, k % len, 100 + k));
    }
    format!(r#"%S = type {{ [{len} x i32], [2 x i32] }}
{global}define void @walk(ptr addrspace(1) %out, i32 %tid) {{
entry:
{alloca}  %c = and i32 %tid, 3
  %row = zext i32 %c to i64
{stores}  br label %loop
loop:
  %k = phi i32 [ 0, %entry ], [ %next, %loop ]
  %i = zext i32 %k to i64
  %p = {gep}, i32 0, i64 %i
  %x = load i32, {ptr} %p, align 4
  %dst = getelementptr inbounds i32, ptr addrspace(1) %out, i64 %i
  store i32 %x, ptr addrspace(1) %dst, align 4
  %next = add nuw nsw i32 %k, 1
  %done = icmp eq i32 %next, {end}
  br i1 %done, label %exit, label %loop
exit:
  ret void
}}
!air.kernel = !{{!0}}
!0 = !{{ptr @walk, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}}
!4 = !{{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"tid"}}
"#)
}

fn check_flat_load(ll: &str, storage: super::StorageClass) {
    use super::{load_bytes, pointer_type_storage_class, Op, Operand};
    let spv = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).unwrap();
    crate::tools::spirv_val_bytes(&spv, std::path::Path::new("")).unwrap();
    let module = load_bytes(&spv).unwrap();
    let mut dynamic_load = false;
    for chain in module.all_inst_iter().filter(|i| {
        matches!(i.class.opcode, Op::InBoundsAccessChain | Op::AccessChain | Op::PtrAccessChain)
            && pointer_type_storage_class(&module, i.result_type.unwrap()) == Some(storage)
    }) {
        assert_eq!(chain.operands.len(), 2, "expected one flat index: {chain:?}");
        let Operand::IdRef(index) = chain.operands[1] else { panic!("missing index") };
        if module.all_inst_iter().any(|i| i.class.opcode == Op::Load
            && i.operands[0] == Operand::IdRef(chain.result_id.unwrap()))
        {
            dynamic_load |= module.all_inst_iter().any(|i| i.result_id == Some(index) && i.class.opcode != Op::Constant);
        }
    }
    assert!(dynamic_load, "missing indexed {storage:?} load");
}

#[test]
fn threadgroup_member_walk_retries_as_words() {
    let ll = member_loop(false, 2, 4);
    let error = crate::native::emit_vulkan_spirv(&ll).unwrap_err();
    assert!(error.contains("past struct member length 2"), "{error}");
    let flat = byte_addressed_locals(&ll).unwrap();
    assert!(flat.contains("global [16 x i32]") && flat.contains("mul i64 %row, 4"), "{flat}");
    check_flat_load(&ll, super::StorageClass::Workgroup);
}

#[test]
fn alloca_member_walk_retries_as_words() {
    let ll = member_loop(true, 2, 4);
    assert!(byte_addressed_locals(&ll).unwrap().contains("alloca [16 x i32]"));
    check_flat_load(&ll, super::StorageClass::Function);
}

fn check_typed(ll: &str) {
    assert!(byte_addressed_locals(ll).is_none());
    crate::translate_native_no_retry_constructed_once(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).unwrap();
}

#[test]
fn two_iterations_stay_in_two_word_member() {
    check_typed(&member_loop(false, 2, 2));
}

#[test]
fn four_iterations_stay_in_four_word_member() {
    check_typed(&member_loop(false, 4, 4));
}

#[test]
fn an_index_out_of_the_member_becomes_words() {
    let ll = member_loop(false, 2, 2);
    for op in ["add i32 %tid, 0", "and i32 %tid, 3", "urem i32 %tid, 4", "add i32 %k, 1", "sub i32 3, %k"] {
        let ll = ll.replace("%i = zext i32 %k", &format!("%idx = {op}\n  %i = zext i32 %idx"));
        assert!(byte_addressed_locals(&ll).is_some(), "{op}");
    }
}

#[test]
fn a_walk_that_counts_down_has_its_largest_index_first() {
    for (len, first, flat) in [(2, 3, true), (4, 3, false)] {
        let ll = member_loop(false, len, 4);
        let down = ll.replace("%k = phi i32 [ 0,", &format!("%k = phi i32 [ {first},")).replace("add nuw nsw i32 %k, 1", "add nsw i32 %k, -1");
        assert_ne!(ll, down);
        assert_eq!(byte_addressed_locals(&down).is_some(), flat, "{down}");
    }
}

#[test]
fn a_possible_walk_that_cannot_be_flattened_stays_typed() {
    let translate = |ll: &str| crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    );
    // A range on the load keeps byte_locals away.
    let certain = member_loop(false, 2, 4).replace("%p, align 4", "%p, align 4, !range !5") + "!5 = !{i32 0, i32 999}\n";
    assert!(byte_addressed_locals(&certain).is_none());
    assert!(translate(&certain).unwrap_err().contains(crate::MEMBER_WALK));
    let possible = certain.replace("icmp eq i32 %next, 4", "icmp eq i32 %next, %tid")
        .replace("%i = zext i32 %k", "%idx = and i32 %k, 3\n  %i = zext i32 %idx");
    // An index of the first member can as well be a walk from the start of the record.
    assert!(translate(&possible).unwrap_err().contains(crate::MEMBER_WALK));
    let possible = possible.replace("i32 0, i64 %i", "i32 1, i64 %i");
    assert!(crate::native::emit_vulkan_spirv(&possible).unwrap_err().contains(crate::MEMBER_WALK));
    translate(&possible).unwrap();
}

#[test]
fn a_record_stepped_by_its_first_member_becomes_words() {
    let ll = member_loop(false, 2, 4).replace("%S = type { [2 x i32], [2 x i32] }", "%S = type { i32, [3 x i32] }")
        .replace("[4 x %S], ptr addrspace(3) @t, i64 0, i64 %row, i32 0, i64 0", "[4 x %S], ptr addrspace(3) @t, i64 0, i64 %row, i32 0")
        .replace("%p = getelementptr inbounds [4 x %S], ptr addrspace(3) @t, i64 0, i64 %row, i32 0, i64 %i",
            "%p = getelementptr inbounds i32, ptr addrspace(3) @t, i64 %i");
    let ll = ll.lines().filter(|line| !line.contains("%p1") && !line.contains("%p3")).collect::<Vec<_>>().join("\n") + "\n";
    assert!(byte_addressed_locals(&ll).unwrap().contains("global [16 x i32]"), "{ll}");
    let whole = ll.replace("i32, ptr addrspace(3) @t, i64 %i", "%S, ptr addrspace(3) @t, i64 %i");
    assert!(byte_addressed_locals(&whole).is_none());
}

#[test]
fn a_32_bit_pointer_difference_counts_bytes() {
    let ll = r#"
@t = internal addrspace(3) global [64 x i8] undef, align 1
define void @walk(ptr addrspace(1) %out, i32 %n) {
entry:
  %i = zext i32 %n to i64
  %p = getelementptr inbounds [64 x i8], ptr addrspace(3) @t, i64 0, i64 %i
  %a = ptrtoint ptr addrspace(3) %p to i64
  %b = trunc i64 %a to i32
  %d = sub i32 %b, ptrtoint (ptr addrspace(3) getelementptr inbounds ([64 x i8], ptr addrspace(3) @t, i64 0, i64 3) to i32)
  store i32 %d, ptr addrspace(1) %out, align 4
  ret void
}
"#;
    let flat = byte_addressed_locals(ll).unwrap();
    assert!(flat.contains("%d = sub i32 %b, 3") && !flat.contains("ptrtoint"), "{flat}");
    assert!(byte_addressed_locals(&ll.replace("store i32 %d,", "store i32 %b,")).is_none());
}

#[test]
fn a_run_time_step_from_a_single_member_becomes_words() {
    let ll = r#"
%S = type { i32, [2 x i32], i32 }
define void @walk(ptr addrspace(1) %out, i32 %n) {
entry:
  %x = alloca %S, align 4
  %a = getelementptr inbounds %S, ptr %x, i64 0, i32 0
  store i32 1, ptr %a, align 4
  %b = getelementptr inbounds %S, ptr %x, i64 0, i32 1, i64 1
  store i32 2, ptr %b, align 4
  %i = zext i32 %n to i64
  %p = getelementptr inbounds i32, ptr %a, i64 %i
  %v = load i32, ptr %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}
"#;
    assert!(byte_addressed_locals(ll).unwrap().contains("alloca [4 x i32]"));
    // From an element of the member array the step stays among its neighbours.
    let inside = ll.replace("i32, ptr %a, i64 %i", "i32, ptr %b, i64 %i");
    assert!(byte_addressed_locals(&inside).is_none());
}

#[test]
fn threadgroup_parameter_word_walks_use_flat_storage() {
    for ll in [include_str!("../../../tests/fixtures/member-walks/B_wload.ll"), include_str!("../../../tests/fixtures/member-walks/B_wdyn.ll")] {
        check_flat_load(ll, super::StorageClass::Workgroup);
    }
}

#[test]
fn all_air_cases_use_one_element_type() {
    let dir = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/byte-locals");
    let mut cases = 0;
    for entry in fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        if path.extension().and_then(|s| s.to_str()) != Some("ll") {
            continue;
        }
        let case = path.file_stem().unwrap().to_str().unwrap();
        let ll = fs::read_to_string(&path).unwrap();
        let out = byte_addressed_locals(&ll).unwrap_or_else(|| panic!("missed {case}"));
        let unit = match case {
            "k71" | "k72" | "k74" | "k137" | "k211" | "k214" => 4,
            "k177" | "k180" | "k182" => 2,
            _ => 1,
        };
        let size = if ll.contains(" = type { <4 x i32>,") { 80 } else { 64 };
        let int = format!("i{}", 8 * unit);
        let array = format!("[{} x {int}]", size / unit);
        let decl = out.lines().find(|s| s.contains(" = alloca ") || s.contains("addrspace(3) global ")).unwrap();
        assert!(decl.contains(&array), "{case}: {decl}");
        let root = decl.split_whitespace().next().unwrap();
        let ptr = if root.starts_with('@') { "ptr addrspace(3)" } else { "ptr" };
        let gep = format!("getelementptr inbounds {array}, {ptr} {root}, i64 0, i64 ");
        let mut addresses = HashSet::new();
        let (mut loads, mut stores) = (0, 0);
        for line in out.lines() {
            if line.contains("addrspace(1)") || line.contains("addrspace(2)") {
                continue;
            }
            let (name, rhs) = line.trim().split_once(" = ").unwrap_or(("", line.trim()));
            assert!(!rhs.starts_with("phi ptr ") && !rhs.starts_with("bitcast ptr "), "{case}: {line}");
            if rhs.contains("getelementptr ") {
                assert!(rhs.starts_with(&gep), "{case}: {line}");
                addresses.insert(name);
            }
            if rhs.starts_with("load ") || rhs.starts_with("store ") {
                let (op, address) = rhs.split_once(", ").unwrap();
                assert_eq!(op.split_whitespace().nth(1), Some(int.as_str()), "{case}: {line}");
                let address = address.split(',').next().unwrap().strip_prefix(ptr).unwrap().trim();
                assert!(addresses.contains(address), "{case}: {line}");
                if rhs.starts_with("load ") {
                    loads += 1;
                } else {
                    stores += 1;
                }
            }
        }
        assert!(loads > 0 && stores > 0, "{case}");
        assert!(!out.contains("i128") && byte_addressed_locals(&out).is_none(), "{case}");
        for line in ll.lines().filter(|l| l.starts_with('!') || l.starts_with("declare ")) {
            assert!(out.lines().any(|s| s == line), "{case}: {line}");
        }
        match case {
            "k5" => assert!(out.contains("%incdec.ptr = add i64 %p.028, 4")),
            "k180" => assert!(out.contains("[ 8, %for.body ]") && out.contains("%incdec.ptr = add i64 %p.028, 2")),
            "k198" => assert!(out.contains(", i64 0, i64 17\n")),
            "k276" => assert_eq!((loads, out.matches("insertelement ").count()), (16, 4)),
            "k279" => assert_eq!((stores, out.matches("extractelement ").count()), (17, 4)),
            _ => {}
        }
        cases += 1;
    }
    assert_eq!(cases, 41);
}

fn local(body: &str) -> String {
    format!("define void @k(i1 %c, i32 %i, ptr %other) {{\nentry:\n  %v = alloca [16 x i8], align 8\n  %p = getelementptr i8, ptr %v, i64 4\n  {body}\n  ret void\n}}\n")
}

fn reject(use_of_pointer: &str) {
    let ll = local(&format!("%x = load i32, ptr %p\n  {use_of_pointer}"));
    assert!(byte_addressed_locals(&ll).is_none(), "{ll}");
}

#[test]
fn no_new_view() {
    assert!(byte_addressed_locals(&local("%x = load i8, ptr %p")).is_none());
    assert!(byte_addressed_locals("define void @k() {\n  %v = alloca { i8, i32 }\n  %p = getelementptr { i8, i32 }, ptr %v, i64 0, i32 1\n  store i32 3, ptr %p\n  ret void\n}\n").is_none());
}

#[test]
fn stored_pointer() {
    reject("store ptr %p, ptr %other");
}

#[test]
fn unknown_call() {
    reject("call void @sink(ptr %p)");
}

#[test]
fn unrelated_comparison() {
    reject("%test = icmp eq ptr %p, %other");
    reject("%test = icmp ne ptr null, %p");
}

#[test]
fn integer_escape() {
    reject("%n = ptrtoint ptr %p to i64\n  %low = and i64 %n, 15");
}

#[test]
fn mixed_select() {
    reject("%q = select i1 %c, ptr %other, ptr %p");
}

#[test]
fn mixed_phi() {
    reject("br i1 %c, label %a, label %b\na:\n  br label %end\nb:\n  br label %end\nend:\n  %q = phi ptr [ %other, %a ], [ %p, %b ]");
}

#[test]
fn atomic_access() {
    reject("%old = atomicrmw add ptr %p, i32 1 monotonic");
    reject("%old = load atomic i32, ptr %p monotonic, align 4");
    reject("store atomic i32 1, ptr %p monotonic, align 4");
}

#[test]
fn shared_global() {
    let ll = "@v = internal addrspace(3) global [8 x i8] undef, align 1
define void @a() {
  store i32 0, ptr addrspace(3) @v
  ret void
}
define void @b() {
  %x = load i8, ptr addrspace(3) @v
  ret void
}
";
    assert!(byte_addressed_locals(ll).is_none());
}

#[test]
fn padded_and_packed_members() {
    let ll = "%S = type { i8, i32, [5 x i8] }
define void @k() {
  %s = alloca %S, align 16
  %p = getelementptr %S, ptr %s, i32 0, i32 1
  %x = load i8, ptr %p
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert!(out.contains("alloca [16 x i8], align 16") && out.contains("%p = add i64 4, 0"), "{out}");
    let packed = ll.replace("{ i8, i32, [5 x i8] }", "<{ i8, i32, [5 x i8] }>");
    let out = byte_addressed_locals(&packed).unwrap();
    assert!(out.contains("alloca [10 x i8]") && out.contains("%p = add i64 1, 0"), "{out}");
}

#[test]
fn float3_stride_and_live_lanes() {
    let ll = "define void @k(i32 %i) {
  %v = alloca [8 x i32], align 16
  %p = getelementptr <3 x float>, ptr %v, i32 %i
  %x = load <3 x float>, ptr %p
  store <3 x float> %x, ptr %v
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert!(out.contains("sext i32 %i to i64") && out.contains("mul i64 %air.bytes.") && out.contains(", 4\n"), "{out}");
    for s in ["load i32,", "store i32 ", "insertelement ", "extractelement "] {
        assert_eq!(out.matches(s).count(), 3, "{out}");
    }
    assert!(!out.contains("i96") && !out.contains("i128"));
}

#[test]
fn signed_index_select_and_compare() {
    let ll = local("%a = getelementptr i16, ptr %p, i32 -1
  %b = getelementptr i16, ptr %p, i32 %i
  %q = select i1 %c, ptr %a, ptr %b
  %same = icmp eq ptr %q, %v");
    let out = byte_addressed_locals(&ll).unwrap();
    assert!(out.contains("%a = add i64 %p, -2") && out.contains("sext i32 %i to i64"), "{out}");
    assert!(out.contains("select i1 %c, i64 %a, i64 %b") && out.contains("icmp eq i64 %q, 0"));
}

#[test]
fn phi_of_geps() {
    let ll = local("br i1 %c, label %a, label %b
a:
  %l = getelementptr i8, ptr %p, i32 -2
  br label %end
b:
  %r = getelementptr i8, ptr %p, i32 2
  br label %end
end:
  %q = phi ptr [ %l, %a ], [ %r, %b ]
  %x = load i16, ptr %q");
    let out = byte_addressed_locals(&ll).unwrap();
    assert!(out.contains("end:\n  %q = phi i64 [ %l, %a ], [ %r, %b ]"), "{out}");
}

#[test]
fn constant_expression_on_phi_edge() {
    let ll = "@v = internal addrspace(3) global [4 x i32] zeroinitializer, align 16
define void @k(i1 %c) {
entry:
  br label %loop
loop:
  %p = phi ptr addrspace(3) [ getelementptr (i8, ptr addrspace(3) @v, i32 3), %entry ], [ %q, %loop ]
  %q = getelementptr i8, ptr addrspace(3) %p, i32 1
  br i1 %c, label %loop, label %done
done:
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert!(out.contains("global [16 x i8] zeroinitializer, align 16"));
    assert!(out.contains("loop:\n  %p = phi i64 [ 3, %entry ], [ %q, %loop ]"), "{out}");
}

#[test]
fn small_memory_intrinsics_use_the_selected_width() {
    let ll = "define void @k(ptr addrspace(1) %buf, i8 %byte) {
  %v = alloca [64 x float], align 16
  call void @llvm.memset.p0.i64(ptr align 16 %v, i8 %byte, i64 256, i1 false)
  call void @llvm.memcpy.p0.p1.i64(ptr %v, ptr addrspace(1) align 1 %buf, i64 8, i1 false)
  %x = load <2 x i32>, ptr %v
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert!(out.contains("alloca [64 x i32], align 16") && out.contains(", 16843009\n"), "{out}");
    assert_eq!(out.matches("store i32 ").count(), 66);
    assert_eq!(out.matches("load i32, ptr addrspace(1)").count(), 2);
    assert!(!out.contains("@llvm.mem"));
    assert!(byte_addressed_locals(&ll.replace("i64 256,", "i64 1028,").replace("[64 x", "[257 x")).is_none());
    reject("call void @llvm.memcpy.p0.p0.i32(ptr %other, ptr %p, i32 %i, i1 false)");
}

#[test]
fn table_copy_skips_padding() {
    let ll = "%C = type { i8, float }
@table = external addrspace(2) constant [4 x %C]
define void @k(i64 %idx) {
  %v = alloca i64, align 8
  %src = getelementptr inbounds [4 x %C], ptr addrspace(2) @table, i64 0, i64 %idx, i32 0
  call void @llvm.memcpy.p0.p2.i64(ptr %v, ptr addrspace(2) %src, i64 8, i1 false)
  %x = load i8, ptr %v
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    for (i, ty) in ["i8", "float"].iter().enumerate() {
        assert!(out.contains(&format!("ptr addrspace(2) @table, i64 0, i64 %idx, i32 {i}\n  %air.bytes.")), "{out}");
        assert!(out.contains(&format!("load {ty}, ptr addrspace(2)")), "{out}");
    }
    assert!(out.contains("bitcast float ") && !out.contains("@llvm.memcpy"));
    assert_eq!(out.matches("store i8 ").count(), 5, "{out}");
    assert!(out.contains("[8 x i8], ptr %v, i64 0, i64 4\n"));
    assert!(!out.contains("getelementptr inbounds i8,"));
}

#[test]
fn table_copy_uses_padded_vector_stride_and_three_lanes() {
    let ll = "%C = type { i8, [2 x <3 x i32>], i8 }
define void @k(ptr addrspace(1) %a, i64 %idx) {
  %v = alloca [16 x i32], align 16
  %src = getelementptr inbounds %C, ptr addrspace(1) %a, i64 %idx, i32 0
  call void @llvm.memcpy.p0.p1.i64(ptr %v, ptr addrspace(1) %src, i64 64, i1 false)
  %p = getelementptr i32, ptr %v, i64 4
  %x = load <3 x i32>, ptr %p
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    for i in 0..2 {
        assert!(out.contains(&format!("%a, i64 %idx, i32 1, i64 {i}\n")), "{out}");
    }
    assert_eq!(out.matches("load <3 x i32>, ptr addrspace(1)").count(), 2);
    assert_eq!(out.matches("extractelement <3 x i32>").count(), 6);
    let offsets: Vec<_> = out.lines().filter_map(|s| {
        s.split_once("[64 x i8], ptr %v, i64 0, i64 ")?.1.parse::<u64>().ok()
    }).collect();
    let expected: Vec<_> = [0u64].into_iter().chain(16..28).chain(32..44).chain([48]).collect();
    assert_eq!(offsets, expected, "{out}");
}

#[test]
fn copy_past_first_array_reaches_the_tag() {
    let ll = "%E = type { [2 x i8], i8 }
@table = external addrspace(2) constant [4 x %E]
define void @k() {
  %v = alloca i32
  call void @llvm.memcpy.p0.p2.i64(ptr %v, ptr addrspace(2) getelementptr inbounds ([4 x %E], ptr addrspace(2) @table, i64 0, i64 2, i32 0, i64 0), i64 3, i1 false)
  %x = load i8, ptr %v
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    for path in ["i32 0, i64 0", "i32 0, i64 1", "i32 1"] {
        assert!(out.contains(&format!("@table, i64 0, i64 2, {path}\n")), "{out}");
    }
    assert_eq!(out.matches("load i8, ptr addrspace(2)").count(), 3);
    assert!(out.contains("[4 x i8], ptr %v, i64 0, i64 2\n"));
}

#[test]
fn only_flat_byte_arrays_allow_stepping_from_the_first_element() {
    let ll = "%S = type { [2 x i8], [2 x i8] }
define void @k(ptr addrspace(1) %a) {
  %v = alloca i32
  %src = getelementptr %S, ptr addrspace(1) %a, i64 0, i32 0
  call void @llvm.memcpy.p0.p1.i64(ptr %v, ptr addrspace(1) %src, i64 4, i1 false)
  %x = load i8, ptr %v
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert!(out.contains("%a, i64 0, i32 1, i64 1\n"), "{out}");
    let flat = ll.replace("{ [2 x i8], [2 x i8] }", "[4 x i8]");
    let out = byte_addressed_locals(&flat).unwrap();
    assert_eq!(out.matches("getelementptr inbounds i8, ptr addrspace(1) %src,").count(), 4, "{out}");
}

#[test]
fn copy_local_to_device_struct() {
    let ll = "%C = type { i8, float }
define void @k(ptr addrspace(1) %a, i64 %idx) {
  %v = alloca i64
  store i8 1, ptr %v
  %p = getelementptr i8, ptr %v, i64 4
  store float 1.0, ptr %p
  %dst = getelementptr inbounds %C, ptr addrspace(1) %a, i64 %idx, i32 0
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %v, i64 8, i1 false)
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert_eq!(out.matches("load i8, ptr ").count(), 5);
    assert!(out.contains("%a, i64 %idx, i32 1\n") && out.contains(" to float\n  store float "), "{out}");
    assert_eq!(out.matches(", ptr addrspace(1) %air.bytes.").count(), 2, "{out}");
    assert!(!out.contains("@llvm.memcpy"));
}

#[test]
fn nested_copy_starts_inside_a_member() {
    let ll = "%Inner = type { i16, half }
%S = type { %Inner, i32 }
define void @k(ptr addrspace(1) %a) {
  %v = alloca i64
  %src = getelementptr %S, ptr addrspace(1) %a, i64 0, i32 0, i32 1
  call void @llvm.memcpy.p0.p1.i64(ptr %v, ptr addrspace(1) %src, i64 6, i1 false)
  %x = load half, ptr %v
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert_eq!(out.matches("%a, i64 0, i32 0, i32 1\n").count(), 2);
    assert!(out.contains("%a, i64 0, i32 1\n") && out.contains("load half, ptr addrspace(1)"), "{out}");
    assert!(out.contains("load i32, ptr addrspace(1)") && !out.contains("load i16, ptr addrspace(1)"));
    assert_eq!(out.matches("store i16 ").count(), 3);
    assert!(out.contains("[4 x i16], ptr %v, i64 0, i64 1\n"));
    assert!(byte_addressed_locals(&ll.replace("i64 6,", "i64 5,")).is_none());
    assert!(byte_addressed_locals(&ll.replace("i16, half", "i16, bfloat")).is_none());
}

#[test]
fn select_between_local_and_table_copy() {
    for (fields, len, count) in [("i8, [6 x i8], i16", 10, 1), ("i8, [4 x i16], i8", 12, 4)] {
        let ll = format!("%C = type {{ {fields} }}
@table = external addrspace(2) constant [4 x %C]
define void @k(i1 %c, i64 %idx) {{
  %a = alloca %C
  %b = alloca %C
  store i8 1, ptr %a
  %src = getelementptr inbounds [4 x %C], ptr addrspace(2) @table, i64 0, i64 %idx, i32 0
  call void @llvm.memcpy.p0.p2.i64(ptr %b, ptr addrspace(2) %src, i64 {len}, i1 false)
  %p = select i1 %c, ptr %a, ptr %b
  %x = load i8, ptr %p
  ret void
}}
");
        let out = byte_addressed_locals(&ll).unwrap();
        assert!(out.contains(&format!("%b = add i64 {len}, 0\n")), "{out}");
        assert!(out.contains("select i1 %c, i64 %a, i64 %b") && !out.contains("@llvm.memcpy"));
        assert!(out.contains("@table, i64 0, i64 %idx, i32 2\n"));
        assert_eq!(out.matches("load i16, ptr addrspace(2)").count(), count);
    }
}

#[test]
fn typed_copy_limit_counts_members() {
    let ll = "define void @k(ptr addrspace(1) %a, i64 %idx) {
  %v = alloca [257 x i64]
  %src = getelementptr [257 x i64], ptr addrspace(1) %a, i64 0, i64 0
  call void @llvm.memcpy.p0.p1.i64(ptr %v, ptr addrspace(1) %src, i64 512, i1 false)
  %x = load i32, ptr %v
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert_eq!(out.matches("load i64, ptr addrspace(1)").count(), 64);
    assert!(byte_addressed_locals(&ll.replace("i64 512", "i64 2056")).is_none());
    assert!(byte_addressed_locals(&ll.replace("i64 0, i64 0", "i64 0, i64 %idx")).is_none());
}

#[test]
fn copy_to_another_local_and_an_unrelated_escape() {
    let ll = local("%dst = alloca [8 x i8]
  %x = load i32, ptr %p
  call void @llvm.memcpy.p0.p0.i32(ptr %dst, ptr %p, i32 8, i1 false)
  %keep = alloca i32
  store i8 1, ptr %keep
  call void @sink(ptr %keep)");
    let out = byte_addressed_locals(&ll).unwrap();
    assert_eq!(out.matches("store i8 ").count(), 9);
    assert_eq!(out.matches("load i8,").count(), 12);
    assert!(out.contains("%keep = alloca i32\n  store i8 1, ptr %keep\n  call void @sink(ptr %keep)"));
}

#[test]
fn booleans_half_and_bfloat_write_only_their_bytes() {
    let ll = local("store i1 %c, ptr %p
  %flag = load i1, ptr %p
  %h = load half, ptr %p
  store half %h, ptr %p
  %b = load bfloat, ptr %p
  store bfloat %b, ptr %p");
    let out = byte_addressed_locals(&ll).unwrap();
    assert!(out.contains("zext i1 %c to i8") && out.contains("%flag = trunc i8 "));
    assert!(out.contains("bitcast half %h to i16") && out.contains("bitcast bfloat %b to i16"));
    assert_eq!(out.matches("store i8 ").count(), 5);
    assert_eq!(out.matches("load i8,").count(), 5);
}

#[test]
fn existing_names_attachments_and_other_functions_survive() {
    let tail = "define void @g() {\n  %v = alloca i32\n  ret void\n}\n!7 = !{!\"unchanged\"}";
    let ll = local("%air.bytes.0 = add i32 %i, 1
  %x = load i16, ptr %p, align 1, !tbaa !7 ; source") + tail;
    let out = byte_addressed_locals(&ll).unwrap();
    assert_eq!(out.matches("%air.bytes.0 = ").count(), 1);
    assert!(out.contains("!tbaa !7") && out.contains("; source\n") && out.ends_with(tail), "{out}");
}

#[test]
fn word_view_steps_by_two_and_preserves_adjacent_bytes() {
    let ll = "define void @k(i32 %i) {
  %a = alloca i32, i32 4, align 8
  %p = getelementptr <2 x i32>, ptr %a, i32 %i
  %x = load <2 x i32>, ptr %p
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert!(out.contains("alloca [4 x i32], align 8"), "{out}");
    assert!(out.contains("%p = mul i64 %air.bytes.") && out.contains(", 2\n"));
    assert_eq!(out.matches("load i32,").count(), 2);
    assert!(out.contains("shl i64 ") && out.contains(", 32\n") && out.contains("or i64 "));
    let store = ll.replace("%x = load <2 x i32>", "store i8 7");
    let out = byte_addressed_locals(&store).unwrap();
    assert_eq!(out.matches("store ").count(), 1);
    assert!(out.contains("store i8 7,") && !out.contains("load "), "{out}");
}

#[test]
fn copy_reads_a_word_array_by_member_into_a_byte_view() {
    let ll = "define void @k() {
  %src = alloca [2 x i32], align 4
  %dst = alloca [8 x i8], align 4
  store i32 42, ptr %src
  call void @llvm.memcpy.p0.p0.i32(ptr %dst, ptr %src, i32 8, i1 false)
  %p = getelementptr i8, ptr %dst, i64 4
  %x = load i32, ptr %p
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    // The source keeps its own type: the copy splits each of its words into bytes.
    assert!(out.contains("alloca [2 x i32]") && out.matches("alloca [8 x i8]").count() == 1, "{out}");
    assert_eq!(out.matches("load i32, ptr %air.bytes.").count(), 2, "{out}");
    assert_eq!(out.matches("load i8,").count(), 4);
    assert_eq!(out.matches("store i8 ").count(), 8);
    assert!(!out.contains("getelementptr inbounds i8,") && !out.contains("@llvm.memcpy."));
}

#[test]
fn arrays_that_two_pointers_swap_become_one() {
    for (space, ptr, decls, a, b) in [
        ("", "ptr", "", "%a", "%b"),
        ("@a = internal addrspace(3) global [8 x i32] undef, align 4\n@b = internal addrspace(3) global { i32, [8 x i32] } undef, align 4\n",
         "ptr addrspace(3)", "global", "@a", "@b"),
    ] {
        let locals = if decls.is_empty() {
            "  %a = alloca [8 x i32], align 4\n  %b = alloca { i32, [8 x i32] }, align 4\n"
        } else { "" };
        let ll = format!("{space}define void @k(ptr addrspace(1) %out, i64 %n) {{
entry:
{locals}  %bv = getelementptr inbounds {{ i32, [8 x i32] }}, {ptr} {b}, i64 0, i32 1
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %j, %loop ]
  %p = phi {ptr} [ {a}, %entry ], [ %qn, %loop ]
  %q = phi {ptr} [ %bv, %entry ], [ %pn, %loop ]
  %x = load i32, {ptr} %p, align 4
  store i32 %x, {ptr} %q, align 4
  %pn = getelementptr inbounds i32, {ptr} %p, i64 1
  %qn = getelementptr inbounds i32, {ptr} %q, i64 1
  %j = add i64 %i, 1
  %end = icmp eq i64 %j, %n
  br i1 %end, label %exit, label %loop
exit:
  ret void
}}
");
        let out = byte_addressed_locals(&ll).unwrap_or_else(|| panic!("two arrays and one pointer: {ll}"));
        // 32 bytes of the first, a word, then the array of the second
        assert!(out.contains("[17 x i32]"), "{out}");
        assert!(out.contains("%p = phi i64 ") && out.contains("%q = phi i64 "), "{out}");
        assert!(!out.contains("phi ptr"), "{out}");
    }
}

#[test]
fn a_whole_record_copy_moves_each_member() {
    let ll = "%C = type { i8, float }
define void @k(ptr addrspace(1) %o) {
  %v = alloca %C
  %w = alloca %C
  %f = getelementptr inbounds %C, ptr %w, i64 0, i32 1
  store float 2.0, ptr %f
  call void @llvm.memcpy.p0.p0.i64(ptr %v, ptr %w, i64 8, i1 false)
  %q = getelementptr i8, ptr %v, i64 4
  %x = load i32, ptr %q
  store i32 %x, ptr addrspace(1) %o
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    assert!(!out.contains("@llvm.memcpy"), "{out}");
    assert!(out.contains("getelementptr inbounds %C, ptr %w, i64 0, i32 1\n") && out.contains("load float, ptr "), "{out}");
}

/// A kernel that reads word `%i` of the first member of record 1; `%x` is an argument with any value.
fn first_member_read(members: &str, prefix: &str) -> String {
    format!(r#"%S = type {{ {members} }}
define void @k(ptr addrspace(1) %out, i32 %x) {{
entry:
  %t = alloca [4 x %S], align 4
{prefix}  %p = getelementptr inbounds [4 x %S], ptr %t, i64 0, i64 1, i32 0, i64 %i
  %v = load i32, ptr %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}}
"#)
}

#[test]
fn an_index_that_may_leave_the_first_member_walks_the_record() {
    let walk = "  %i = zext i32 %x to i64\n";
    let records = "  %r = shl i32 %x, 3\n  %l = and i32 %x, 1\n  %n = or i32 %r, %l\n  %i = zext i32 %n to i64\n";
    for (members, prefix) in [("[4 x i32], [4 x i32]", walk), ("<4 x i32>, [4 x i32]", walk), ("<3 x i32>, i32", walk), ("[4 x i32], [4 x i32]", records)] {
        let ll = first_member_read(members, prefix);
        assert!(byte_addressed_locals(&ll).is_some_and(|flat| flat.contains("x i32], align")), "{ll}");
    }
    // the element of `[4 x {i32}]`, as in an array of atomics
    let ll = first_member_read("[4 x { i32 }], [4 x i32]", walk).replace("i32 0, i64 %i", "i32 0, i64 %i, i32 0");
    assert!(byte_addressed_locals(&ll).is_some(), "{ll}");
}

#[test]
fn an_index_that_stays_in_the_first_member_keeps_its_type() {
    let masked = "  %l = and i32 %x, 3\n  %i = zext i32 %l to i64\n";
    let shifted = "  %l = lshr i32 %x, 30\n  %i = zext i32 %l to i64\n";
    let guarded = "  %in = icmp ult i32 %x, 4\n  br i1 %in, label %then, label %end\nend:\n  ret void\nthen:\n  %i = zext i32 %x to i64\n";
    let left = "  %in = icmp ugt i32 %x, 3\n  br i1 %in, label %end, label %then\nend:\n  ret void\nthen:\n  %i = zext i32 %x to i64\n";
    let shared = "  %i = zext i32 %x to i64\n  %q = getelementptr inbounds [4 x %S], ptr %t, i64 0, i64 0, i32 1, i64 %i\n  store i32 1, ptr %q, align 4\n";
    for prefix in [masked, shifted, guarded, left, shared] {
        let ll = first_member_read("[4 x i32], [4 x i32]", prefix);
        assert!(byte_addressed_locals(&ll).is_none(), "{ll}");
    }
    // One more than the member holds is outside.
    assert!(byte_addressed_locals(&first_member_read("[4 x i32], [4 x i32]", &guarded.replace("%x, 4", "%x, 5"))).is_some());
}

#[test]
fn atomics_in_a_walked_record_work_on_its_words() {
    let ll = "%A = type { i32 }
%S = type { [4 x i32], [4 x %A] }
@t = internal addrspace(3) global [2 x %S] undef, align 4
define void @k(ptr addrspace(1) %o, i32 %x) {
  %i = zext i32 %x to i64
  %p = getelementptr inbounds [2 x %S], ptr addrspace(3) @t, i64 0, i64 0, i32 0, i64 %i
  store i32 3, ptr addrspace(3) %p, align 4
  %q = getelementptr inbounds [2 x %S], ptr addrspace(3) @t, i64 0, i64 1, i32 1, i64 2, i32 0
  %v = tail call i32 @air.atomic.local.add.u.i32(ptr addrspace(3) nocapture %q, i32 1, i32 0, i32 1, i1 true)
  store i32 %v, ptr addrspace(1) %o, align 4
  ret void
}
";
    let out = byte_addressed_locals(ll).unwrap();
    let call = out.lines().find(|line| line.contains("@air.atomic")).unwrap();
    assert!(out.contains("global [16 x i32]") && call.contains("  %v = tail call i32 @air.atomic.local.add.u.i32(ptr addrspace(3) nocapture %air.bytes."), "{out}");
}

#[test]
fn a_loop_from_an_unknown_start_keeps_the_index_in_the_first_member() {
    let walk = |step: u32| format!("  %in = icmp ult i32 %x, 4
  br i1 %in, label %loop, label %end
end:
  ret void
loop:
  %n = phi i32 [ %x, %entry ], [ %m, %loop ]
  %m = add i32 %n, {step}
  %more = icmp ult i32 %n, 2
  br i1 %more, label %loop, label %then
then:
  %i = zext i32 %n to i64
");
    assert!(byte_addressed_locals(&first_member_read("[4 x i32], [4 x i32]", &walk(2))).is_none());
    assert!(byte_addressed_locals(&first_member_read("[4 x i32], [4 x i32]", &walk(3))).is_some());
}

#[test]
fn a_moved_record_is_read_before_it_is_written() {
    let ll = first_member_read("[4 x i32], [4 x i32]", "  %i = zext i32 %x to i64
  %s = getelementptr inbounds [4 x %S], ptr %t, i64 0, i64 %i
  call void @llvm.memmove.p0.p0.i64(ptr align 4 %t, ptr align 4 %s, i64 32, i1 false)
");
    let out = byte_addressed_locals(&ll).unwrap();
    let copy = &out[..out.find("%p = ").unwrap()];
    assert_eq!((copy.matches(" = load i32").count(), copy.matches("  store i32").count()), (8, 8), "{out}");
    assert!(copy.rfind(" = load i32") < copy.find("  store i32"), "{out}");
}

#[test]
fn an_unknown_index_of_a_first_array_is_refused_when_nothing_can_be_flattened() {
    let ll = member_loop(false, 2, 2).replace("%i = zext i32 %k", "%idx = add i32 %k, %tid\n  %i = zext i32 %idx")
        .replace("%p, align 4", "%p, align 4, !range !5") + "!5 = !{i32 0, i32 999}\n";
    assert!(byte_addressed_locals(&ll).is_none());
    let result = crate::translate_native_no_retry_constructed_with_options(
        &ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    );
    assert!(result.unwrap_err().contains(crate::MEMBER_WALK));
}

#[test]
fn a_view_with_other_rows_names_the_element_by_whole_rows() {
    let view = |member: &str, view: &str| format!(r#"%A = type {{ i32, float }}
%S = type {{ i32, {member}, i32 }}
define void @k(ptr addrspace(1) %out, i32 %x) {{
entry:
  %t = alloca %S, align 4
  %m = getelementptr inbounds %S, ptr %t, i64 0, i32 1
  %l = and i32 %x, 3
  %i = zext i32 %l to i64
  %p = getelementptr inbounds {view}, ptr %m, i64 0, i64 %i
  %v = load i32, ptr %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}}
"#);
    // [2 x [2 x i32]]: element 3 is [1][1]
    let rows = crate::native::emit_vulkan_spirv(&view("[2 x [2 x i32]]", "[4 x i32]")).unwrap();
    let asm = crate::disassemble(&rows).unwrap();
    assert!(asm.contains("OpShiftRightArithmetic"), "{asm}");
    // `{ {i32}, i32 }`: a step from the wrapped scalar leaves its member
    let step = view("{ { i32 }, i32 }", "i32").replace("ptr %m, i64 0,", "ptr %m,").replace("i64 0, i32 1\n", "i64 0, i32 1, i32 0, i32 0\n");
    assert!(crate::native::emit_vulkan_spirv(&step).unwrap_err().contains("steps out of a struct member"));
    assert!(byte_addressed_locals(&step).is_some());
    let pairs = view("[3 x %A]", "[6 x i32]");
    assert!(crate::native::emit_vulkan_spirv(&pairs).unwrap_err().contains("names another place"));
    assert!(byte_addressed_locals(&pairs).is_some());
}

#[test]
fn a_pointer_that_a_loop_moves_out_of_its_member_becomes_words() {
    let walk = |step: u32, moved: &str| format!(r#"%S = type {{ [4 x i32], [4 x i32] }}
define void @k(ptr addrspace(1) %out, i32 %x) {{
entry:
  %t = alloca [2 x %S], align 4
  %first = getelementptr inbounds [2 x %S], ptr %t, i64 0, i64 0, i32 0, i64 0
  br label %loop
loop:
  %n = phi i32 [ 0, %entry ], [ %m, %loop ]
  %q = phi ptr [ %first, %entry ], [ %r, %loop ]
  %r = getelementptr inbounds i32, ptr %q, i64 {step}
  store i32 %x, ptr {moved}, align 4
  %m = add nuw nsw i32 %n, 1
  %done = icmp eq i32 %m, 3
  br i1 %done, label %end, label %loop
end:
  %p = getelementptr inbounds [2 x %S], ptr %t, i64 0, i64 0, i32 1, i64 2
  %v = load i32, ptr %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}}
"#);
    for (step, moved, words) in [(1, "%q", false), (1, "%r", false), (3, "%q", true), (2, "%r", true)] {
        let result = crate::native::emit_vulkan_spirv(&walk(step, moved));
        assert_eq!(result.is_err_and(|error| error.contains(crate::MEMBER_WALK)), words, "{step} {moved}");
    }
    // An end that is not known: the pointer can as well walk the record.
    let unknown = walk(1, "%q").replace("%m, 3", "%m, %x");
    assert!(crate::native::emit_vulkan_spirv(&unknown).unwrap_err().contains(crate::MEMBER_WALK));
    assert!(byte_addressed_locals(&unknown).is_some());
}

#[test]
fn many_variables_do_not_read_the_function_again() {
    use std::fmt::Write;
    const N: usize = 300;
    let (mut allocas, mut body) = (String::new(), String::new());
    for n in 0..N {
        writeln!(allocas, "  %v{n} = alloca [4 x i32], align 4").unwrap();
        writeln!(body, "  %p{n} = getelementptr inbounds i8, ptr %v{n}, i64 4\n  store float %x, ptr %p{n}, align 4\n  \
            %q{n} = getelementptr inbounds [4 x i32], ptr %v{n}, i64 0, i64 1\n  %l{n} = load i32, ptr %q{n}, align 4").unwrap();
    }
    let ll = format!("define void @many(float %x) {{\nentry:\n{allocas}{body}  ret void\n}}\n");
    let read = &crate::native::byte_locals::LINES_READ;
    read.with(|lines| lines.set(0));
    let flat = byte_addressed_locals(&ll).unwrap();
    assert_eq!(flat.matches("alloca [16 x i8]").count(), N);
    assert!(!flat.contains("getelementptr inbounds i8"), "{flat}");
    let read = read.with(|lines| lines.get());
    assert!(read < 40 * N, "{read} lines for {N} variables");
}

#[test]
fn a_refused_attempt_is_not_made_again_in_the_same_modes() {
    let ll = member_loop(false, 2, 4);
    let once = || crate::translate_native_no_retry_constructed_once(
        &ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).unwrap_err();
    let refused = || crate::REFUSED.with(|refused| refused.borrow().len());
    crate::with_parse_cache(|| {
        let error = once();
        assert_eq!((once(), refused()), (error, 1));
        crate::with_wider_memory(once);
        assert_eq!(refused(), 2, "another mode is another attempt");
    });
    assert_eq!(refused(), 0);
}

#[test]
fn a_live_call_without_a_function_ends_the_retries() {
    let ll = member_loop(false, 2, 4)
        .replace("exit:\n", "exit:\n  call void @f.MTL_UNRESOLVED_VISIBLE_FN()\n")
        .replace("!air.kernel =", "declare void @f.MTL_UNRESOLVED_VISIBLE_FN()\n!air.kernel =");
    crate::with_parse_cache(|| {
        let error = crate::translate_native_no_retry_constructed_with_options(
            &ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
        ).unwrap_err();
        assert!(error.contains("past struct member") && error.ends_with("no linked function supplies it"), "{error}");
        assert_eq!(crate::REFUSED.with(|refused| refused.borrow().len()), 1, "{error}");
    });
}

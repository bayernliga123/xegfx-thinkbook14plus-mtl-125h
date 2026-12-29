//! Opaque pointers can name a whole aggregate at the address of element zero.
use crate::native::emit_vulkan_spirv;
use crate::passes::Stage;
use crate::{disassemble, tools};

fn native_text(ll: &str) -> String {
    disassemble(&emit_vulkan_spirv(ll).expect("emit scalar access")).expect("disassemble")
}

fn checked_text(ll: &str) -> String {
    // Inspect the native chains before the buffer passes combine indices.
    let asm = native_text(ll);
    let spv = crate::translate_native_no_retry(ll, Stage::Kernel).expect("translate kernel");
    tools::spirv_val_bytes(&spv, std::path::Path::new("")).expect("spirv-val");
    asm
}

fn definition<'a, 'b>(lines: &'a [Vec<&'b str>], id: &str) -> &'a [&'b str] {
    lines
        .iter()
        .find(|line| line.first() == Some(&id) && line.get(1) == Some(&"="))
        .map(|line| &line[2..])
        .unwrap_or_else(|| panic!("missing earlier definition of {id}"))
}

fn check_half_pointer<'a>(lines: &[Vec<&'a str>], ptr: &str, depth: usize) -> &'a str {
    let chain = definition(lines, ptr);
    assert!(matches!(chain[0], "OpInBoundsAccessChain" | "OpAccessChain"));
    let pointer = definition(lines, chain[1]);
    assert_eq!(pointer[0], "OpTypePointer");
    assert_eq!(definition(lines, pointer[2]), ["OpTypeFloat", "16"]);
    assert!(chain.len() >= 3 + depth, "{chain:?}");
    for index in &chain[chain.len() - depth..] {
        let zero = definition(lines, index);
        assert!(matches!(
            zero,
            ["OpConstant", _, "0"] | ["OpConstantNull", _]
        ));
    }
    pointer[1]
}

fn check_stores(asm: &str, depth: usize, expected: usize) -> &str {
    let mut storage = None;
    let lines: Vec<Vec<_>> = asm
        .lines()
        .map(|l| l.split_whitespace().collect())
        .collect();
    let mut found = 0;
    for (i, line) in lines.iter().enumerate() {
        if let ["OpStore", ptr, value, ..] = line.as_slice() {
            let before = &lines[..i];
            storage = Some(check_half_pointer(before, ptr, depth));
            let cast = definition(before, value);
            assert_eq!(cast[0], "OpBitcast", "{asm}");
            assert_eq!(definition(before, cast[1]), ["OpTypeFloat", "16"]);
            let source = definition(before, cast[2]);
            assert_eq!(definition(before, source[1]), ["OpTypeInt", "16", "0"]);
            found += 1;
        }
    }
    assert_eq!(found, expected, "{asm}");
    storage.expect("a scalar store")
}

// Keep the source truncation, pointer bitcast and first store of each packed_half3.
fn kernel(
    n: u32,
    record: &str,
    member: u32,
    size: u32,
    alignment: u32,
    fields: &str,
    extra: &str,
) -> String {
    format!(
        r#"
%struct.T{n} = type {record}
define void @y{n}(ptr addrspace(1) readonly "air-buffer-no-alias" %b, ptr addrspace(1) writeonly "air-buffer-no-alias" %s) {{
entry:
  %src = getelementptr inbounds i32, ptr addrspace(1) %b, i64 7
  %word = load i32, ptr addrspace(1) %src, align 4
  %conv = trunc i32 %word to i16
  %h = getelementptr inbounds %struct.T{n}, ptr addrspace(1) %s, i64 1, i32 {member}
  %p = bitcast ptr addrspace(1) %h to ptr addrspace(1)
  store i16 %conv, ptr addrspace(1) %p, align {alignment}
{extra}
  ret void
}}

!air.kernel = !{{!0}}
!0 = !{{ptr @y{n}, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.struct_type_info", !5, !"air.arg_type_size", i32 {size}, !"air.arg_type_align_size", i32 {alignment}, !"air.arg_type_name", !"T{n}", !"air.arg_name", !"s"}}
!5 = !{{{fields}}}
"#
    )
}

#[test]
fn y0_store_after_half_must_reach_lane_zero() {
    let ll = kernel(
        0,
        "{ half, [3 x half] }",
        1,
        8,
        2,
        r#"i32 0, i32 2, i32 0, !"half", !"a", i32 2, i32 6, i32 0, !"packed_half3", !"h""#,
        "",
    );
    check_stores(&checked_text(&ll), 1, 1);
}

#[test]
fn y1_first_array_must_not_receive_i16() {
    let ll = kernel(
        1,
        "{ [3 x half], half }",
        0,
        8,
        2,
        r#"i32 0, i32 6, i32 0, !"packed_half3", !"h", i32 6, i32 2, i32 0, !"half", !"a""#,
        "",
    );
    check_stores(&checked_text(&ll), 1, 1);
}

#[test]
fn y2_store_after_float_must_bitcast() {
    let ll = kernel(
        2,
        "{ float, [3 x half], half }",
        1,
        12,
        4,
        r#"i32 0, i32 4, i32 0, !"float", !"f", i32 4, i32 6, i32 0, !"packed_half3", !"h", i32 10, i32 2, i32 0, !"half", !"a""#,
        "",
    );
    check_stores(&checked_text(&ll), 1, 1);
}

#[test]
fn y6_odd_offset_must_reach_half() {
    let ll = kernel(
        6,
        "<{ i8, [3 x half], half }>",
        1,
        9,
        1,
        r#"i32 0, i32 1, i32 0, !"uchar", !"t", i32 1, i32 6, i32 0, !"packed_half3", !"h", i32 7, i32 2, i32 0, !"half", !"a""#,
        "",
    );
    check_stores(&native_text(&ll), 1, 1);
    // A directly bound nine-byte record violates the default Vulkan block layout.
    // Validate the same packed GEP via a physical address in an argument buffer.
    let indirect = ll
        .replace(
            "writeonly \"air-buffer-no-alias\" %s",
            "readonly \"air-buffer-no-alias\" %args",
        )
        .replace(
            "  %h =",
            "  %s = load ptr addrspace(1), ptr addrspace(1) %args, align 8\n  %h =",
        )
        .replace("!2 = !{!3, !4}", "!2 = !{!3, !6}");
    let indirect = format!(
        r#"{indirect}
!6 = !{{i32 1, !"air.buffer", !"air.buffer_size", i32 8, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"ulong", !"air.arg_name", !"args"}}
"#
    );
    let asm = checked_text(&indirect);
    assert_eq!(check_stores(&asm, 1, 1), "PhysicalStorageBuffer");
}

#[test]
fn y7_under_aligned_store_must_bitcast() {
    let ll = kernel(
        7,
        "{ half, [3 x half], half }",
        1,
        10,
        1,
        r#"i32 0, i32 2, i32 0, !"half", !"t", i32 2, i32 6, i32 0, !"packed_half3", !"h", i32 8, i32 2, i32 0, !"half", !"a""#,
        "",
    );
    check_stores(&checked_text(&ll), 1, 1);
}

#[test]
fn y8_both_arrays_must_reach_lane_zero() {
    let ll = kernel(
        8,
        "{ [3 x half], [3 x half], float }",
        0,
        16,
        4,
        r#"i32 0, i32 6, i32 0, !"packed_half3", !"h", i32 6, i32 6, i32 0, !"packed_half3", !"g", i32 12, i32 4, i32 0, !"float", !"f""#,
        r#"
  %g = getelementptr inbounds %struct.T8, ptr addrspace(1) %s, i64 2, i32 1
  %q = bitcast ptr addrspace(1) %g to ptr addrspace(1)
  store i16 %conv, ptr addrspace(1) %q, align 2"#,
    );
    check_stores(&checked_text(&ll), 1, 2);
}

#[test]
fn y9_float_prefix_must_not_change_half_store() {
    let ll = kernel(
        9,
        "{ [3 x float], [3 x half], half, float }",
        1,
        24,
        4,
        r#"i32 0, i32 12, i32 0, !"packed_float3", !"p", i32 12, i32 6, i32 0, !"packed_half3", !"h", i32 18, i32 2, i32 0, !"half", !"g", i32 20, i32 4, i32 0, !"float", !"f""#,
        "",
    );
    check_stores(&checked_text(&ll), 1, 1);
}

fn constant_load(bits: u32) -> String {
    let ll = format!(
        r#"
%struct.R = type {{ half, [3 x half] }}
define void @k(ptr addrspace(2) readonly "air-buffer-no-alias" %s, ptr addrspace(1) "air-buffer-no-alias" %o) {{
entry:
  %h = getelementptr inbounds %struct.R, ptr addrspace(2) %s, i64 0, i32 1
  %p = bitcast ptr addrspace(2) %h to ptr addrspace(2)
  %v = load i{bits}, ptr addrspace(2) %p, align 2
  %r = zext i{bits} %v to i32
  store i32 %r, ptr addrspace(1) %o, align 4
  ret void
}}

!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.buffer_size", i32 8, !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !5, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 2, !"air.arg_type_name", !"R", !"air.arg_name", !"s"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
!5 = !{{i32 0, i32 2, i32 0, !"half", !"a", i32 2, i32 6, i32 0, !"packed_half3", !"h"}}
"#
    );
    checked_text(&ll)
}

fn check_load(asm: &str, narrow: bool) {
    let lines: Vec<Vec<_>> = asm
        .lines()
        .map(|l| l.split_whitespace().collect())
        .collect();
    let (i, store) = lines
        .iter()
        .enumerate()
        .find(|(_, l)| l.first() == Some(&"OpStore"))
        .expect("store of the extended bits");
    let before = &lines[..i];
    let extend = definition(before, store[2]);
    assert_eq!(extend[0], "OpUConvert", "{asm}");
    let mut cast = definition(before, extend[2]);
    if narrow {
        assert_eq!(cast[0], "OpUConvert", "{asm}");
        assert_eq!(definition(before, cast[1]), ["OpTypeInt", "8", "0"]);
        cast = definition(before, cast[2]);
    }
    assert_eq!(cast[0], "OpBitcast", "{asm}");
    assert_eq!(definition(before, cast[1]), ["OpTypeInt", "16", "0"]);
    let load = definition(before, cast[2]);
    assert_eq!(load[0], "OpLoad", "{asm}");
    assert_eq!(definition(before, load[1]), ["OpTypeFloat", "16"]);
    let _ = check_half_pointer(before, load[2], 1);
}

#[test]
fn constant_load_must_bitcast_the_half_element() {
    check_load(&constant_load(16), false);
}

#[test]
fn byte_load_must_still_truncate_half_bits() {
    check_load(&constant_load(8), true);
}

fn workgroup_store(aggregate: &str, depth: usize) {
    let ll = format!(
        r#"
@tile = internal unnamed_addr addrspace(3) global {aggregate} undef, align 8
define void @k(ptr addrspace(1) readonly "air-buffer-no-alias" %b) {{
entry:
  %w = load i32, ptr addrspace(1) %b, align 4
  %v = trunc i32 %w to i16
  store i16 %v, ptr addrspace(3) @tile, align 2
  ret void
}}

!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}}
"#
    );
    let asm = checked_text(&ll);
    assert_eq!(check_stores(&asm, depth, 1), "Workgroup");
}

#[test]
fn nested_array_store_must_index_both_arrays() {
    workgroup_store("[2 x [3 x half]]", 2);
}

#[test]
fn struct_store_must_descend_into_first_array() {
    workgroup_store("{ [3 x half], i16 }", 2);
}

#[test]
fn vector_store_must_target_one_lane() {
    workgroup_store("<4 x half>", 1);
}

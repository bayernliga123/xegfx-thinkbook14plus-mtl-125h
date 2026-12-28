//! The device-address fallback for a buffer pointer chosen at run time: one kernel per form. `a`, `b` and `o` are
//! device buffers, `c` a constant uint that selects. What the outputs compute is checked against the CPU outside
//! the tests; here each form translates to valid SPIR-V that addresses memory.

use super::*;
use metal2vulkan::passes::Stage;

const D: &str = "ptr addrspace(1)";

fn kernel(spaces: [u32; 2], body: &str, extra: &str) -> String {
    let [first, second] = spaces;
    let buffer = |index: u32, space: u32, size: u32, name: &str| {
        format!(
            "!{} = !{{i32 {index}, !\"air.buffer\", !\"air.location_index\", i32 {index}, i32 1, !\"air.read_write\", \
             !\"air.address_space\", i32 {space}, !\"air.arg_type_size\", i32 {size}, !\"air.arg_type_align_size\", \
             i32 {size}, !\"air.arg_type_name\", !\"uint\", !\"air.arg_name\", !\"{name}\"}}\n",
            17 + index
        )
    };
    let body = body.replace("P ", &format!("{D} "));
    format!(
        "%struct.S = type {{ i32, i16, i8, i8, [3 x i32] }}\n%struct.P = type <{{ i8, i32, i16, i8 }}>\n\
         %struct.W = type {{ i32, i32, i32, i32, i32 }}\n{}\n\
         define void @k(ptr addrspace({first}) %a, ptr addrspace({second}) %b, ptr addrspace(1) %o, ptr addrspace(2) %c) {{\n\
         \x20 %n = load i32, ptr addrspace(2) %c, align 4\n  %n1 = and i32 %n, 1\n  %t = icmp ne i32 %n1, 0\n\
         \x20 %w = zext i32 %n to i64\n{body}\n}}\n\
         !air.kernel = !{{!14}}\n!14 = !{{ptr @k, !15, !16}}\n!15 = !{{}}\n!16 = !{{!17, !18, !19, !20}}\n{}{}{}{}",
        extra.replace("P ", &format!("{D} ")),
        buffer(0, first, 4, "a"),
        buffer(1, second, 4, "b"),
        buffer(2, 1, 4, "o"),
        buffer(3, 2, 4, "c"),
    )
}

fn translate(ll: &str) -> Result<Vec<u8>, String> {
    metal2vulkan::reset_retry_thread_state();
    translate_one(ll, Stage::Kernel)
}

fn words(spv: &[u8]) -> Vec<u32> {
    spv.chunks_exact(4).map(|w| u32::from_le_bytes(w.try_into().unwrap())).collect()
}

fn addresses(spv: &[u8]) -> bool {
    let module = rspirv::dr::load_bytes(spv).unwrap();
    module.capabilities.iter().any(|i| {
        i.operands == [rspirv::dr::Operand::Capability(rspirv::spirv::Capability::PhysicalStorageBufferAddresses)]
    })
}

fn check(name: &str, ll: &str) {
    let spv = translate(ll).unwrap_or_else(|e| panic!("{name}: {e}\n{ll}"));
    validate(name, &spv);
}

fn validate(name: &str, spv: &[u8]) {
    let mut options = spirv_tools::val::ValidatorOptions::default();
    options.scalar_block_layout = true;
    spirv_tools::val::Validator::validate(
        &spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)),
        &words(spv),
        Some(options),
    )
    .unwrap_or_else(|e| panic!("{name}: {e}"));
}

/// A form the other ways refuse: it translates, and only through addresses.
fn form(name: &str, body: &str, extra: &str) {
    let ll = kernel([1, 1], body, extra);
    check(name, &ll);
    assert!(addresses(&translate(&ll).unwrap()), "{name} no longer needs the fallback");
}

/// A form that descriptors express as well, so no address is needed.
fn direct_form(name: &str, body: &str, extra: &str) {
    let ll = kernel([1, 1], body, extra);
    check(name, &ll);
    assert!(!addresses(&translate(&ll).unwrap()), "{name} went through addresses");
}

const LOAD_O: &str = "  %v = load i32, P %p, align 4\n  store i32 %v, P %o, align 4\n  ret void";

#[test]
fn a_member_and_a_dynamic_step_from_a_chosen_struct() {
    form("member", "
  %x = getelementptr i8, P %a, i64 20
  %y = getelementptr i32, P %b, i64 10
  %p = select i1 %t, P %x, P %y
  %e = getelementptr %struct.S, P %p, i64 0, i32 4, i64 %w
  %v = load i32, P %e, align 4
  store i32 %v, P %o, align 4
  %f = getelementptr %struct.S, P %p, i64 0, i32 1
  %h = load i16, P %f, align 4
  %z = zext i16 %h to i32
  %o1 = getelementptr i32, P %o, i64 1
  store i32 %z, P %o1, align 4
  ret void", "");
}

#[test]
fn null_as_one_arm_and_a_comparison_with_it() {
    form("null", &format!("
  %p = select i1 %t, P %a, P null
  %z = icmp eq P %p, null
  br i1 %z, label %none, label %some
some:
{LOAD_O}
none:
  ret void"), "");
}

#[test]
fn stores_and_atomics_through_a_chosen_pointer() {
    direct_form("store", "
  %x = getelementptr i32, P %o, i64 2
  %y = getelementptr i32, P %o, i64 12
  %p = select i1 %t, P %x, P %y
  %s = getelementptr i32, P %p, i64 %w
  store i32 41, P %s, align 4
  %m = getelementptr %struct.S, P %p, i64 0, i32 1
  store i16 7, P %m, align 2
  %v = call i32 @air.atomic.global.add.u.i32(P %p, i32 5, i32 0, i32 2, i1 true)
  store i32 %v, P %o, align 4
  ret void", "declare i32 @air.atomic.global.add.u.i32(P , i32, i32, i32, i1)");
}

#[test]
fn a_chosen_pointer_passed_to_and_returned_by_helpers() {
    // the other ways already translate this one
    check("argument", &kernel([1, 1], "
  %p = select i1 %t, P %a, P %b
  %v = call i32 @read(P %p, i32 %n)
  store i32 %v, P %o, align 4
  ret void", "define internal i32 @read(P %q, i32 %k) {
  %w = zext i32 %k to i64
  %e = getelementptr i32, P %q, i64 %w
  %v = load i32, P %e, align 4
  ret i32 %v
}"));
    check("returned", &kernel([1, 1], &format!("
  %p = call P @pick(i1 %t, P %a, P %b)
{LOAD_O}"), "define internal P @pick(i1 %t, P %x, P %y) {
  %r = select i1 %t, P %x, P %y
  ret P %r
}"));
    check("two returns", &kernel([1, 1], "
  %p = call P @member(i1 %t, P %a, P %b)
  %h = load i16, P %p, align 2
  %z = zext i16 %h to i32
  store i32 %z, P %o, align 4
  ret void", "define internal P @member(i1 %t, P %x, P %y) {
  br i1 %t, label %l, label %r
l:
  %m = getelementptr %struct.S, P %x, i64 0, i32 1
  ret P %m
r:
  %q = getelementptr %struct.S, P %y, i64 0, i32 1
  ret P %q
}"));
}

#[test]
fn a_halfword_step_from_a_member_of_a_chosen_struct() {
    // what a helper that returns one of two members leaves once it is inlined
    direct_form("member then step", "
  %0 = bitcast P %a to ptr addrspace(1)
  %1 = bitcast P %b to ptr addrspace(1)
  %s = select i1 %t, P %0, P %1
  %m = getelementptr %struct.S, P %s, i64 0, i32 1
  %h = load i16, P %m, align 2
  %z = zext i16 %h to i32
  store i32 %z, P %o, align 4
  %next = getelementptr i16, P %m, i64 1
  %g = load i16, P %next, align 2
  %y = zext i16 %g to i32
  %o1 = getelementptr i32, P %o, i64 1
  store i32 %y, P %o1, align 4
  ret void", "");
}

#[test]
fn a_loop_that_walks_a_pointer_chosen_of_three_to_an_end_pointer() {
    form("loop", "
  %two = icmp ugt i32 %n, 2
  %x = select i1 %t, P %a, P %b
  %y = getelementptr i32, P %b, i64 8
  %s = select i1 %two, P %y, P %x
  %end = getelementptr i32, P %s, i64 %w
  br label %head
head:
  %p = phi P [ %s, %0 ], [ %next, %body ]
  %sum = phi i32 [ 0, %0 ], [ %more, %body ]
  %done = icmp eq P %p, %end
  br i1 %done, label %exit, label %body
body:
  %v = load i32, P %p, align 4
  %more = add i32 %sum, %v
  %next = getelementptr i32, P %p, i64 1
  br label %head
exit:
  store i32 %sum, P %o, align 4
  ret void", "");
}

#[test]
fn pointers_of_two_buffers_are_compared_and_ordered() {
    form("compare", "
  %p = select i1 %t, P %a, P %b
  %q = getelementptr i32, P %p, i64 %w
  %same = icmp eq P %p, %a
  %less = icmp ult P %p, %q
  %s = zext i1 %same to i32
  %l = zext i1 %less to i32
  %sum = add i32 %s, %l
  store i32 %sum, P %o, align 4
  ret void", "");
}

#[test]
fn four_arms_of_a_switch() {
    form("switch", &format!("
  %y = getelementptr i32, P %b, i64 5
  switch i32 %n, label %d [ i32 0, label %x0
    i32 1, label %x1
    i32 2, label %x2 ]
x0:
  br label %j
x1:
  br label %j
x2:
  br label %j
d:
  br label %j
j:
  %p = phi P [ %a, %x0 ], [ %b, %x1 ], [ %y, %x2 ], [ null, %d ]
{LOAD_O}"), "");
}

#[test]
fn packed_members_are_read_and_written_at_one_byte_alignment() {
    form("packed", "
  %p = select i1 %t, P %a, P %b
  %e = getelementptr %struct.P, P %p, i64 %w
  %f = getelementptr %struct.P, P %e, i64 0, i32 1
  %v = load i32, P %f, align 1
  %x = getelementptr i8, P %o, i64 9
  %y = getelementptr i8, P %o, i64 17
  %q = select i1 %t, P %x, P %y
  store i32 %v, P %q, align 1
  %g = load <4 x float>, P %f, align 1
  store <4 x float> %g, P %q, align 2
  ret void", "");
}

#[test]
fn a_struct_is_copied_from_and_to_a_chosen_pointer() {
    let declare = "declare void @llvm.memcpy.p0.p1.i64(ptr, P , i64, i1)
declare void @llvm.memcpy.p1.p0.i64(P , ptr, i64, i1)";
    direct_form("copy from", "
  %s = alloca %struct.S, align 4
  %p = select i1 %t, P %a, P %b
  %e = getelementptr %struct.S, P %p, i64 %w
  call void @llvm.memcpy.p0.p1.i64(ptr %s, P %e, i64 20, i1 false)
  %f = getelementptr %struct.S, ptr %s, i64 0, i32 4, i64 2
  %v = load i32, ptr %f, align 4
  store i32 %v, P %o, align 4
  ret void", declare);
    let body = "
  %s = alloca %struct.W, align 4
  %p = select i1 %t, P %a, P %b
  call void @llvm.memcpy.p0.p1.i64(ptr %s, P %p, i64 20, i1 false)
  %x = getelementptr %struct.W, P %o, i64 1
  %y = getelementptr %struct.W, P %o, i64 2
  %q = select i1 %t, P %x, P %y
  call void @llvm.memcpy.p1.p0.i64(P %q, ptr %s, i64 20, i1 false)
  ret void";
    direct_form("copy to", body, declare);
    // members narrower than a word are taken out of the words
    let narrow = kernel([1, 1], &body.replace("struct.W", "struct.S"), declare);
    check("narrow", &narrow);
}

#[test]
fn chosen_pointers_kept_in_a_local_array() {
    form("array", "
  %arr = alloca [2 x ptr addrspace(1)], align 8
  %x = select i1 %t, P %a, P %b
  %e0 = getelementptr [2 x ptr addrspace(1)], ptr %arr, i64 0, i64 0
  store P %x, ptr %e0, align 8
  %e1 = getelementptr [2 x ptr addrspace(1)], ptr %arr, i64 0, i64 1
  store P %b, ptr %e1, align 8
  %k = zext i32 %n1 to i64
  %e = getelementptr [2 x ptr addrspace(1)], ptr %arr, i64 0, i64 %k
  %p = load P , ptr %e, align 8
  %v = load i32, P %p, align 4
  store i32 %v, P %o, align 4
  ret void", "");
}

#[test]
fn two_constant_buffers() {
    let ll = kernel([2, 2], "
  %x = getelementptr i8, ptr addrspace(2) %a, i64 20
  %y = getelementptr i32, ptr addrspace(2) %b, i64 10
  %p = select i1 %t, ptr addrspace(2) %x, ptr addrspace(2) %y
  %e = getelementptr %struct.S, ptr addrspace(2) %p, i64 0, i32 4, i64 %w
  %v = load i32, ptr addrspace(2) %e, align 4
  store i32 %v, P %o, align 4
  ret void", "");
    check("constant", &ll);
    let spv = translate(&ll).unwrap();
    let module = rspirv::dr::load_bytes(&spv).unwrap();
    let loads = module.all_inst_iter().filter(|i| i.class.opcode == rspirv::spirv::Op::Load).count();
    // the selector, the two addresses' words and the value itself: none of it replaced by a zero
    assert!(addresses(&spv) && loads >= 6, "{loads} loads");
}

#[test]
fn a_constant_table_as_an_arm_becomes_a_number() {
    let ll = kernel([2, 1], "
  %g = getelementptr [4 x i32], ptr addrspace(2) @table, i64 0, i64 1
  %p = select i1 %t, ptr addrspace(2) %g, ptr addrspace(2) %a
  %z = icmp eq ptr addrspace(2) %p, null
  br i1 %z, label %none, label %some
some:
  %e = getelementptr i32, ptr addrspace(2) %p, i64 %w
  %v = load i32, ptr addrspace(2) %e, align 4
  store i32 %v, P %o, align 4
  ret void
none:
  ret void", "@table = internal addrspace(2) constant [4 x i32] [i32 11, i32 12, i32 13, i32 14], align 4");
    check("a table or a buffer", &ll);
    let named = translate(&ll).unwrap().windows(18).any(|name| name == b"nvmtl.arena.tables");
    assert!(named, "another way takes this now");
}

#[test]
fn a_fragment_shader_chooses_between_two_buffers() {
    let ll = kernel([1, 1], "
  %x = getelementptr i8, P %a, i64 20
  %y = getelementptr i32, P %b, i64 10
  %p = select i1 %t, P %x, P %y
  %e = getelementptr %struct.S, P %p, i64 0, i32 4, i64 %w
  %v = load i32, P %e, align 4
  store i32 %v, P %o, align 4
  ret void", "")
    .replace("!air.kernel", "!air.fragment");
    metal2vulkan::reset_retry_thread_state();
    let spv = translate_one(&ll, Stage::Fragment).unwrap_or_else(|e| panic!("{e}"));
    assert!(addresses(&spv));
}

/// The plugin asks for the A8 or sampler variant after the pipeline has accepted the shader.
#[test]
fn a_variant_translates_what_the_plain_shader_does() {
    let ll = kernel([1, 1], "
  %x = getelementptr i8, P %a, i64 20
  %y = getelementptr i32, P %b, i64 10
  %p = select i1 %t, P %x, P %y
  %e = getelementptr %struct.S, P %p, i64 0, i32 4, i64 %w
  %v = load i32, P %e, align 4
  store i32 %v, P %o, align 4
  ret void", "")
        .replace("!air.kernel", "!air.fragment");
    for a8 in [0, 1] {
        let c = |s: &str| std::ffi::CString::new(s).unwrap();
        let json = c(&format!("{{\"samplers\":{{}},\"constants\":{{}},\"a8_targets\":{a8}}}"));
        let (ll, stage, mut err) = (c(&ll), c("fragment"), [0 as c_char; 512]);
        let (mut out, mut len) = (std::ptr::null_mut(), 0);
        let rc = unsafe { nvmtl_translate_samplers(ll.as_ptr(), stage.as_ptr(), json.as_ptr(), &mut out, &mut len, err.as_mut_ptr(), err.len()) };
        assert_eq!(rc, 0, "a8 {a8}: {:?}", unsafe { CStr::from_ptr(err.as_ptr()) });
        assert!(addresses(unsafe { std::slice::from_raw_parts(out, len) }));
        nvmtl_translate_free(out, len);
    }
}

#[test]
fn an_ordinary_choice_keeps_its_descriptors() {
    // two values picked from two buffers: the other ways translate this, so it never reaches the fallback
    let ll = kernel([1, 1], &format!("
  %p = select i1 %t, P %a, P %b
{LOAD_O}"), "");
    let spv = translate(&ll).unwrap();
    assert!(!addresses(&spv));
    metal2vulkan::reset_retry_thread_state();
    let first = translate_with_pointer_retry(&ll, |ll| translate_one_as_written(ll, Stage::Kernel)).unwrap();
    assert_eq!(spv, first);
}

#[test]
fn a_shader_without_a_choice_is_not_retried() {
    let ll = kernel([1, 1], "  ret void", "");
    let out = metal2vulkan::chosen_pointer_bda_retry::<()>(&ll, Err("refused".into()), |_| unreachable!());
    assert_eq!(out, Err("refused".into()));
}

#[test]
fn a_float_atomic_on_a_byte_buffer_goes_through_its_address() {
    use rspirv::spirv::{Op, StorageClass};
    metal2vulkan::reset_retry_thread_state();
    let ll = include_str!("../../translator/tests/fixtures/block-memory/at12.ll");
    let module = rspirv::dr::load_bytes(translate(ll).unwrap()).unwrap();
    let variables = module.types_global_values.iter().filter(|i| i.class.opcode == Op::Variable);
    assert!(variables.into_iter().all(|i| i.operands[0] != rspirv::dr::Operand::StorageClass(StorageClass::Workgroup)));
    assert_eq!(module.all_inst_iter().filter(|i| i.class.opcode == Op::AtomicFAddEXT).count(), 2);
}

#[test]
fn a_walking_local_pointer_minus_its_array_is_an_offset() {
    metal2vulkan::reset_retry_thread_state();
    translate(include_str!("../../translator/tests/fixtures/block-memory/wk10.ll")).unwrap();
}

// Exercise the last attempt even for forms the descriptor path can already handle.
fn retry(ll: &str) -> Result<Vec<u8>, String> {
    on_large_stack(TRANSLATE_STACK_BYTES, || {
        metal2vulkan::reset_retry_thread_state();
        metal2vulkan::chosen_pointer_bda_retry(ll, Err("refused".into()), |text| {
            translate_with_pointer_retry(text, |s| translate_one_as_written(s, Stage::Kernel))
        })
    })?
}

#[test]
fn two_helper_stores_reach_one_local_field() {
    let ll = kernel([1, 1], &format!("
  %slot = alloca %Box, align 8
  %f = getelementptr %Box, ptr %slot, i64 0, i32 0
  br i1 %t, label %yes, label %no
yes:
  call void @put(ptr %slot, P %a)
  br label %join
no:
  call void @put(ptr %slot, P %b)
  br label %join
join:
  %p = load P , ptr %f, align 8
{LOAD_O}"), "%Box = type { ptr addrspace(1) }
define internal void @put(ptr %slot, P %v) {
  %f = getelementptr %Box, ptr %slot, i64 0, i32 0
  store P %v, ptr %f, align 8
  ret void
}");
    check("inlined slot", &ll);
    validate("inlined slot retry", &retry(&ll).unwrap());
}

#[test]
fn local_constant_addresses_survive_a_copy_and_dynamic_index() {
    let ll = kernel([2, 2], "
  %s = alloca [2 x ptr addrspace(2)], align 8
  %d = alloca [2 x ptr addrspace(2)], align 8
  call void @llvm.memset.p0.i64(ptr %s, i8 0, i64 16, i1 false)
  %a0 = getelementptr [2 x ptr addrspace(2)], ptr %s, i64 0, i64 0
  %a1 = getelementptr [2 x ptr addrspace(2)], ptr %s, i64 0, i64 1
  store ptr addrspace(2) %a, ptr %a0, align 8
  store ptr addrspace(2) %b, ptr %a1, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %d, ptr %s, i64 16, i1 false)
  %index = zext i32 %n1 to i64
  %e = getelementptr [2 x ptr addrspace(2)], ptr %d, i64 0, i64 %index
  %p = load ptr addrspace(2), ptr %e, align 8
  %v = load i32, ptr addrspace(2) %p, align 4
  store i32 %v, P %o, align 4
  ret void", "declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)");
    let spv = retry(&ll).unwrap();
    validate("copied addresses", &spv);
    assert!(addresses(&spv));
}

#[test]
fn the_retry_cannot_give_a_constant_table_a_device_address() {
    let ll = kernel([2, 1], "
  %s = alloca ptr addrspace(2), align 8
  %g = getelementptr [2 x i32], ptr addrspace(2) @table, i64 0, i64 1
  store ptr addrspace(2) %g, ptr %s, align 8
  %p = load ptr addrspace(2), ptr %s, align 8
  %v = load i32, ptr addrspace(2) %p, align 4
  store i32 %v, P %o, align 4
  ret void", "@table = internal addrspace(2) constant [2 x i32] [i32 1, i32 2], align 4");
    let err = retry(&ll).unwrap_err();
    assert!(err.contains("no device address"), "{err}");
}

#[test]
fn a_successful_slot_translation_keeps_the_first_bytes() {
    let ll = kernel([1, 1], &format!("
  %s = alloca ptr addrspace(1), align 8
  store P %a, ptr %s, align 8
  %p = load P , ptr %s, align 8
{LOAD_O}"), "");
    let spv = translate(&ll).unwrap();
    let first = on_large_stack(TRANSLATE_STACK_BYTES, || {
        translate_with_pointer_retry(&ll, |s| translate_one_as_written(s, Stage::Kernel))
    }).unwrap().unwrap();
    assert_eq!(spv, first);
}

#[test]
fn integer_address_bits_alone_trigger_the_fallback() {
    let ll = kernel([1, 1], "
  %p = getelementptr i32, P %a, i64 %w
  %addr = ptrtoint P %p to i64
  %mask = and i64 %addr, 15
  %low = trunc i64 %mask to i32
  store i32 %low, P %o, align 4
  ret void", "");
    // the address comes from the table as a number and is never made a pointer
    validate("address bits", &retry(&ll).unwrap());
}

#[test]
fn two_words_move_an_address_to_a_byte_indexed_field() {
    let ll = kernel([1, 1], &format!("
  %s = alloca ptr addrspace(1), align 8
  %d = alloca {{ i32, ptr addrspace(1) }}, align 8
  %f = getelementptr i8, ptr %d, i64 8
  store P %a, ptr %s, align 8
  %lo = load i32, ptr %s, align 8
  %sh = getelementptr i8, ptr %s, i64 4
  %hi = load i32, ptr %sh, align 4
  store i32 %lo, ptr %f, align 8
  %dh = getelementptr i8, ptr %f, i64 4
  store i32 %hi, ptr %dh, align 4
  %p = load P , ptr %f, align 8
{LOAD_O}"), "");
    validate("word copy", &retry(&ll).unwrap());
}

#[test]
fn a_selected_element_and_its_first_member_compare_equal() {
    check("inline struct array equality", &kernel([1, 1], "
  %u = alloca [4 x { i32, i32 }], align 4
  %v = alloca [4 x { i32, i32 }], align 4
  %x = getelementptr inbounds [4 x { i32, i32 }], ptr %u, i64 0, i64 1
  %y = getelementptr inbounds [4 x { i32, i32 }], ptr %v, i64 0, i64 1
  %f = getelementptr inbounds [4 x { i32, i32 }], ptr %u, i64 0, i64 1, i32 0
  %g = getelementptr inbounds [4 x { i32, i32 }], ptr %u, i64 0, i64 2
  %p = select i1 %t, ptr %x, ptr %y
  %other = icmp eq i32 %n, 1
  %q = select i1 %other, ptr %f, ptr %g
  %eq = icmp eq ptr %p, %q
  %z = zext i1 %eq to i32
  store i32 %z, P %o, align 4
  ret void", ""));
}

#[test]
fn a_store_through_a_phi_of_local_objects_updates_only_one() {
    let ll = kernel([1, 1], &format!("
  %x = alloca %Box, align 8
  %y = alloca %Box, align 8
  %f = getelementptr %Box, ptr %x, i64 0, i32 1
  store P %a, ptr %f, align 8
  br i1 %t, label %l, label %r
l:
  br label %join
r:
  br label %join
join:
  %s = phi ptr [ %x, %l ], [ %y, %r ]
  %g = getelementptr %Box, ptr %s, i64 0, i32 1
  store P %b, ptr %g, align 8
  %p = load P , ptr %f, align 8
{LOAD_O}"), "%Box = type { i32, ptr addrspace(1) }");
    check("slot phi", &ll);
    validate("slot phi retry", &retry(&ll).unwrap());
}

#[test]
fn a_whole_local_store_carries_an_inserted_address() {
    let ll = kernel([1, 1], "
  %slot = alloca %Box, align 8
  %q = getelementptr i32, P %b, i64 %w
  %x = insertvalue %Box zeroinitializer, P %q, 0
  %y = insertvalue %Box %x, i32 %n, 1
  store %Box %y, ptr %slot, align 8
  %f = getelementptr %Box, ptr %slot, i64 0, i32 0
  %p = load P , ptr %f, align 8
  %v = load i32, P %p, align 4
  %sum = add i32 %v, %n
  store i32 %sum, P %o, align 4
  ret void", "%Box = type { ptr addrspace(1), i32 }");
    check("inserted address", &ll);
    validate("inserted address retry", &retry(&ll).unwrap());
}

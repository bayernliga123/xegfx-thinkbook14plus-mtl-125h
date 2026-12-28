use super::*;
use crate::{passes::Stage, tools};

const CALL: &str = "call void @h(ptr addrspace(3) %buf, i32 %i, ptr addrspace(1) %out)";
const MID: &str = "call void @m(ptr addrspace(3) %buf, i32 %i, ptr addrspace(1) %out)";
const ALIAS: &str = "bitcast ptr addrspace(3) %buf to ptr addrspace(3)";
const WORD: &str = "%p = getelementptr i32, ptr addrspace(3) %buf, i32 %i
  store i32 %i, ptr addrspace(3) %p, align 4";
const WIDE: &str = "
define internal void @wide(ptr addrspace(3) %buf, i32 %i) {
  %p = getelementptr i64, ptr addrspace(3) %buf, i32 %i
  store i64 0, ptr addrspace(3) %p, align 8
  ret void
}";

fn middle(alias: &str) -> String {
    format!("
define internal void @m(ptr addrspace(3) %buf, i32 %i, ptr addrspace(1) %out) {{
  %q = {alias}
  call void @h(ptr addrspace(3) %q, i32 %i, ptr addrspace(1) %out)
  ret void
}}")
}

fn kernel(space: u32, entry: &str, helpers: &str, access: &str) -> Module {
    let (binding, mode) = if space == 3 {
        (0, "read_write")
    } else {
        (1, "read")
    };
    let ll = format!(r#"
define void @k(ptr addrspace(1) %out, ptr addrspace({space}) %buf, i32 %i) {{
  {entry}
  ret void
}}
{helpers}
define internal void @h(ptr addrspace({space}) %buf, i32 %i, ptr addrspace(1) %out) {{
  {access}
  %v = load i32, ptr addrspace({space}) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4, !5}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 {binding}, i32 1, !"air.{mode}", !"air.address_space", i32 {space}, !"air.arg_type_name", !"void", !"air.arg_name", !"buf"}}
!5 = !{{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}}
"#);
    let bytes = crate::translate_native_no_retry(&ll, Stage::Kernel).expect("translate");
    tools::spirv_val_bytes(&bytes, &std::env::temp_dir()).expect("validate");
    load_bytes(&bytes).unwrap()
}

fn mixed_views(first: &str, helpers: &str) -> Module {
    let body = format!("{first}\n  call void @wide(ptr addrspace(3) %buf, i32 %i)");
    kernel(3, &body, &format!("{helpers}{WIDE}"), WORD)
}

#[test]
fn mixed() {
    check_words(&mixed_views(CALL, ""), &[3, 3, 6, 7]);
}

#[test]
fn mid() {
    check_words(&kernel(3, MID, &middle(ALIAS), WORD), &[3, 3]);
}

#[test]
fn midmixed() {
    check_words(&mixed_views(MID, &middle(ALIAS)), &[3, 3, 6, 7]);
}

#[test]
fn off8() {
    let m = middle("getelementptr i8, ptr addrspace(3) %buf, i64 16");
    check_words(&kernel(3, MID, &m, WORD), &[7, 7]);
}

#[test]
fn workgroup_alias_gep_with_float_store() {
    let access = format!("%q = {ALIAS}
  %p = getelementptr i32, ptr addrspace(3) %q, i32 %i
  store float 1.0, ptr addrspace(3) %p, align 4");
    check_words(&kernel(3, CALL, "", &access), &[3, 3]);
}

fn nested_array(space: u32) {
    let entry = format!("%q = bitcast ptr addrspace({space}) %buf to ptr addrspace({space})
  call void @h(ptr addrspace({space}) %q, i32 %i, ptr addrspace(1) %out)");
    let gep = format!("%p = getelementptr [1 x [64 x i32]], ptr addrspace({space}) %buf, i32 0, i32 0, i32 %i");
    let module = kernel(space, &entry, "", &gep);
    check_words(&module, &[3]);
}

#[test]
fn device_nested_array() {
    nested_array(1);
}

#[test]
fn constant_nested_array() {
    nested_array(2);
}

#[test]
fn typed_workgroup_atomic() {
    let entry = format!("%a = getelementptr i64, ptr addrspace(3) %buf, i32 %i
  call void @air.atomic.local.max.u.i64(ptr addrspace(3) %a, i64 1, i32 0, i32 1, i1 true)
  {MID}");
    let helpers = format!(
        "{}\ndeclare void @air.atomic.local.max.u.i64(ptr addrspace(3), i64, i32, i32, i1)",
        middle(ALIAS)
    );
    let module = kernel(3, &entry, &helpers, "%p = getelementptr i64, ptr addrspace(3) %buf, i32 %i");
    assert!(module.all_inst_iter().any(|i| i.class.opcode == Op::AtomicUMax));
}

#[test]
fn typed_workgroup_array() {
    let helpers = format!(
        "@shared = internal addrspace(3) global [64 x i32] undef, align 4\n{}",
        middle(ALIAS)
    );
    let module = kernel(
        3,
        &MID.replace("%buf", "@shared"),
        &helpers,
        "%p = getelementptr [64 x i32], ptr addrspace(3) %buf, i64 0, i32 %i",
    );
    check_words(&module, &[3]);
}

// For invocation x=3 and dispatch origin zero, follow the indices actually read and written.
fn check_words(module: &Module, expected: &[u32]) {
    let mut values = HashMap::default();
    let mut slots = HashMap::default();
    let mut accesses = Vec::new();
    let asm = module.disassemble();
    assert!(!asm.contains("OpTypeInt 8 "), "{asm}");
    for i in module.all_inst_iter() {
        let arg = |n: usize| super::super::cfg::id_ref_operand(&i.operands[n]).unwrap();
        let value = match i.class.opcode {
            Op::Constant => match i.operands[0] {
                Operand::LiteralBit32(x) => x,
                _ => continue,
            },
            Op::CompositeExtract => 3,
            Op::IAdd => values[&arg(0)] + values[&arg(1)],
            Op::IMul => values[&arg(0)] * values[&arg(1)],
            Op::UDiv => values[&arg(0)] / values[&arg(1)],
            Op::AccessChain | Op::InBoundsAccessChain => {
                let storage = pointer_type_storage_class(module, i.result_type.unwrap());
                if let Some(sc @ (StorageClass::Workgroup | StorageClass::StorageBuffer)) = storage {
                    let index = values[&arg(i.operands.len() - 1)];
                    slots.insert(i.result_id.unwrap(), (sc, index));
                }
                continue;
            }
            Op::Load | Op::Store => {
                if let Some(&(sc, index)) = slots.get(&arg(0)) {
                    if sc == StorageClass::Workgroup || i.class.opcode == Op::Load {
                        accesses.push(index);
                    }
                }
                if i.class.opcode == Op::Store {
                    continue;
                }
                0
            }
            _ => continue,
        };
        values.insert(i.result_id.unwrap(), value);
    }
    assert_eq!(accesses, expected, "{asm}");
}

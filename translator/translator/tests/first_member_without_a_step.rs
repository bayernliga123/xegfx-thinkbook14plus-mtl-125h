//! LLVM may name the first member of a struct by the struct's own address, and Metal code may write that member in
//! another width (`*(device uchar *)b = x; b->c = y;`). The other members must still lie at their own places: a member
//! number became an element number of the type of that first access, the step into an array that is the first member was
//! lost behind a pointer variable, and a first store of another width was refused.
use metal2vulkan::passes::Stage;
use metal2vulkan::{disassemble, translate_sanitized_native};

mod support;
use support::Val;

fn translate(types: &str, size: u32, body: &str) -> Result<String, String> {
    let ll = format!(
        r#"target triple = "air64_v28-apple-macosx26.7.0"
{types}
define void @k(ptr addrspace(1) noundef %b, ptr addrspace(1) noundef %o) {{
{body}
  ret void
}}
!air.kernel = !{{!0}}
!air.version = !{{!5}}
!air.language_version = !{{!6}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 {size}, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"R", !"air.arg_name", !"b"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
!5 = !{{i32 2, i32 8, i32 0}}
!6 = !{{!"Metal", i32 4, i32 0, i32 0}}
"#
    );
    let dir = std::env::temp_dir().join(format!("m2v_first_member_{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    disassemble(&translate_sanitized_native(&ll, Stage::Kernel, &dir)?)
}

/// What the kernel stores to `o[0]` when every place of `b` holds the digits of its path.
fn stored(asm: &str) -> u64 {
    let digits = |path: &[u64]| path.iter().skip(1).fold(0, |n, i| n * 10 + i);
    let stores = support::run(asm, &|_| Val::List(vec![Val::Int(0); 3]), &|_, _, path| Val::Int(digits(path)));
    let [(_, _, value)] = &stores[..] else { panic!("one store, not {stores:?}\n{asm}") };
    value.int()
}

#[test]
fn a_step_into_the_first_array_behind_a_pointer_variable_is_kept() {
    let asm = translate(
        "%struct.R = type { [2 x %struct.E], i64 }\n%struct.E = type { i64, i64 }",
        40,
        "  %slot = alloca ptr addrspace(1), align 8
  %p = getelementptr inbounds %struct.R, ptr addrspace(1) %b, i64 1
  store ptr addrspace(1) %p, ptr %slot, align 8
  %l = load ptr addrspace(1), ptr %slot, align 8
  %r = getelementptr inbounds %struct.R, ptr addrspace(1) %l, i64 1
  %q = getelementptr inbounds [2 x %struct.E], ptr addrspace(1) %r, i64 0, i64 1
  %m = getelementptr inbounds %struct.E, ptr addrspace(1) %q, i32 0, i32 1
  %v = load i64, ptr addrspace(1) %m, align 8
  %t = trunc i64 %v to i32
  store i32 %t, ptr addrspace(1) %o, align 4",
    )
    .unwrap();
    assert_eq!(stored(&asm), 2011, "b[2].first[1].second\n{asm}");
}

/// The bytes that narrow stores write: each one divides its constant place by four to find the word.
fn written_bytes(asm: &str) -> Vec<u64> {
    let words = || asm.lines().map(|l| l.split_whitespace().collect::<Vec<_>>());
    let constant = |id: &str| words().find(|w| w.len() == 5 && w[0] == id && w[2] == "OpConstant").and_then(|w| w[4].parse().ok());
    let mut bytes: Vec<u64> = words().filter(|w| w.get(2) == Some(&"OpUDiv")).filter_map(|w| constant(w[4])).collect();
    bytes.sort();
    bytes
}

#[test]
fn a_first_store_of_another_width_leaves_the_members_in_place() {
    // Offsets 0, 4, 6 and 8: member 2 lies at bytes 6 and 7 whatever the first store was.
    for (ty, value, first) in [("i8", "7", 1), ("i16", "7", 2)] {
        let body = format!(
            "  store {ty} {value}, ptr addrspace(1) %b, align 4
  %p = getelementptr inbounds %struct.R, ptr addrspace(1) %b, i64 0, i32 2
  store i16 9, ptr addrspace(1) %p, align 2"
        );
        let asm = translate("%struct.R = type { i32, i8, i16, i32 }", 12, &body).unwrap_or_else(|e| panic!("{ty}: {e}"));
        let mut want: Vec<u64> = (0..first).collect();
        want.extend([6, 7]);
        assert_eq!(written_bytes(&asm), want, "{ty}\n{asm}");
    }
}

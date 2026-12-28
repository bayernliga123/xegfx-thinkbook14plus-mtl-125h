//! A buffer used as two types has two variables. SPIR-V lets a compiler assume that they share no memory unless both
//! carry Aliased; Mesa then read bytes of a buffer before the word store that had written them.
use metal2vulkan::passes::Stage;
use metal2vulkan::{disassemble, translate_sanitized_native};
use std::collections::BTreeMap;

// The pointer that is chosen between two buffers gets its own byte variable for %s next to the word variable of the store.
const WORDS_THEN_BYTES: &str = r#"target triple = "air64_v28-apple-macosx26.5.0"

define void @k(ptr addrspace(1) %s, ptr addrspace(1) %a, ptr addrspace(1) %o, i32 %gid) {
entry:
  %slot = zext i32 %gid to i64
  %w = getelementptr inbounds i32, ptr addrspace(1) %s, i64 %slot
  STORE
  %odd = trunc i32 %gid to i1
  %p = select i1 %odd, ptr addrspace(1) %a, ptr addrspace(1) %s
  %at = mul i64 %slot, 5
  %b = getelementptr inbounds i8, ptr addrspace(1) %p, i64 %at
  %v = load i8, ptr addrspace(1) %b, align 1
  %x = zext i8 %v to i32
  %d = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %slot
  store i32 %x, ptr addrspace(1) %d, align 4
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!6 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"gid"}
"#;

/// Binding -> (variables, variables with Aliased, variables with NonWritable).
fn buffers(store: &str) -> BTreeMap<String, (usize, usize, usize)> {
    let spv = translate_sanitized_native(&WORDS_THEN_BYTES.replace("STORE", store), Stage::Kernel, &std::env::temp_dir()).expect("translate");
    let asm = disassemble(&spv).unwrap();
    let words = asm.lines().map(|l| l.split_whitespace().collect::<Vec<_>>()).collect::<Vec<_>>();
    let marked = |id: &str, mark: &str| words.iter().filter(|w| w.len() == 3 && w[0] == "OpDecorate" && w[1] == id && w[2] == mark).count();
    let mut out = BTreeMap::new();
    for w in words.iter().filter(|w| w.len() == 4 && w[0] == "OpDecorate" && w[2] == "Binding") {
        let e = out.entry(w[3].to_string()).or_insert((0, 0, 0));
        e.0 += 1;
        e.1 += marked(w[1], "Aliased");
        e.2 += marked(w[1], "NonWritable");
    }
    out
}

#[test]
fn a_written_buffer_with_two_types_is_aliased() {
    let found = buffers("store i32 %gid, ptr addrspace(1) %w, align 4");
    let (variables, aliased, read_only) = found["0"];
    assert!(variables == 1 || (aliased == variables && read_only == 0), "{found:?}");
    assert!(variables > 1, "one variable now serves both types, this test needs another shader: {found:?}");
    assert_eq!((found["1"], found["2"]), ((1, 0, 1), (1, 0, 0)), "one variable needs no mark: {found:?}");
}

#[test]
fn a_buffer_that_is_only_read_stays_movable() {
    let found = buffers("%unused = load i32, ptr addrspace(1) %w, align 4\n  %more = add i32 %unused, 1\n  %e = getelementptr inbounds i32, ptr addrspace(1) %o, i64 9\n  store i32 %more, ptr addrspace(1) %e, align 4");
    let (variables, aliased, read_only) = found["0"];
    assert_eq!((aliased, read_only), (0, variables), "{found:?}");
}

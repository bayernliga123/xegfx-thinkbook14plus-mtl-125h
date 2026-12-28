use super::super::emit_vulkan_spirv;
use super::*;
use crate::disassemble;
use crate::passes::Stage;

const HEAD: &str = r#"
target triple = "spirv-unknown-vulkan1.2"
%struct.L = type { i8, i64 }
%struct.P = type { i8, i32 }
%union.U = type { %struct.L }
%union.V = type { <3 x float> }
"#;

fn kernel(body: &str) -> String {
    format!(
        "{HEAD}define void @k(ptr addrspace(1) %out, i32 %i) {{\nentry:\n{body}  ret void\n}}\n\n\
         !air.kernel = !{{!0}}\n!0 = !{{ptr @k, !1, !2}}\n!1 = !{{}}\n!2 = !{{!3, !4}}\n\
         !3 = !{{i32 0, !\"air.buffer\", !\"air.location_index\", i32 0, i32 1, !\"air.read_write\", \
         !\"air.address_space\", i32 1, !\"air.arg_type_name\", !\"ulong\", !\"air.arg_name\", !\"out\"}}\n\
         !4 = !{{i32 1, !\"air.thread_position_in_grid\", !\"air.arg_type_name\", !\"uint\", !\"air.arg_name\", !\"i\"}}\n"
    )
}

/// An access as one number over padding that can hold data: the first attempt refuses it.
fn refused(body: &str) {
    let error = emit_vulkan_spirv(&kernel(body)).expect_err("typed access over padding");
    assert!(error.contains("padding that can hold data"), "{error}");
}

#[test]
fn a_union_read_as_one_number_keeps_the_padding_of_its_first_member() {
    let body = "  %u = alloca [2 x %union.U], align 8\n  %p = getelementptr inbounds [2 x %union.U], ptr %u, i64 0, i64 0\n\
                \x20 %v = load i64, ptr addrspace(1) %out\n  store i64 %v, ptr %p, align 8\n\
                \x20 %r = load i64, ptr %p, align 8\n  %s = lshr i64 %r, 8\n  store i64 %s, ptr addrspace(1) %out\n";
    refused(body);
    let tmp = std::env::temp_dir().join(format!("metal2vulkan_padded_union_{}", std::process::id()));
    let _ = std::fs::create_dir_all(&tmp);
    crate::translate_sanitized_native(&kernel(body), Stage::Kernel, &tmp).expect("the retry takes it");
}

#[test]
fn a_computed_number_over_the_padding_of_a_record_is_data() {
    let alloca = "  %a = alloca [2 x %struct.P], align 4\n  %p = getelementptr inbounds [2 x %struct.P], ptr %a, i64 0, i32 %i\n";
    refused(&format!("{alloca}  %w = zext i32 %i to i64\n  %v = mul i64 %w, 72340172838076673\n  store i64 %v, ptr %p, align 4\n"));
    refused(&format!("{alloca}  %r = load i64, ptr %p, align 4\n  %s = lshr i64 %r, 8\n  store i64 %s, ptr addrspace(1) %out\n"));
    // A `trunc` that keeps one byte of the padding looks at it; one to the first member does not.
    refused(&format!("{alloca}  %r = load i64, ptr %p, align 4\n  %s = trunc i64 %r to i16\n  %t = zext i16 %s to i64\n  store i64 %t, ptr addrspace(1) %out\n"));
    let low = format!("{alloca}  %r = load i64, ptr %p, align 4\n  %s = trunc i64 %r to i8\n  %t = zext i8 %s to i64\n  store i64 %t, ptr addrspace(1) %out\n");
    emit_vulkan_spirv(&kernel(&low)).expect("first attempt");
}

#[test]
fn a_record_copied_as_one_number_stays_typed() {
    let body = "  %a = alloca [2 x %struct.P], align 4\n  %p = getelementptr inbounds [2 x %struct.P], ptr %a, i64 0, i32 %i\n\
                \x20 %q = getelementptr inbounds [2 x %struct.P], ptr %a, i64 0, i64 0\n\
                \x20 store i64 8589934593, ptr %q, align 4\n  %r = load i64, ptr %q, align 4\n  store i64 %r, ptr %p, align 4\n";
    emit_vulkan_spirv(&kernel(body)).expect("first attempt");
}

#[test]
fn a_union_of_a_vector_of_three_has_the_fourth_lane() {
    let body = "  %u = alloca %union.V, align 16\n  %v = load <4 x float>, ptr addrspace(1) %out\n\
                \x20 store <4 x float> %v, ptr %u, align 16\n  %r = load <4 x float>, ptr %u, align 16\n\
                \x20 store <4 x float> %r, ptr addrspace(1) %out\n";
    let asm = disassemble(&emit_vulkan_spirv(&kernel(body)).expect("first attempt")).expect("disassemble");
    assert!(!asm.lines().any(|line| line.contains("OpTypeVector") && line.ends_with(" 3")), "{asm}");
}

#[test]
fn a_bitcast_to_four_bytes_defines_the_id_a_phi_already_names() {
    let body = "  %r = alloca <4 x i8>, align 4\n  br label %l\nl:\n  %j = phi i32 [ 0, %entry ], [ %next, %l ]\n\
                \x20 %p = phi <4 x i8> [ <i8 7, i8 0, i8 0, i8 0>, %entry ], [ %v, %l ]\n  %v = bitcast i32 %j to <4 x i8>\n\
                \x20 store <4 x i8> %p, ptr %r, align 4\n  %next = add i32 %j, 1\n  %done = icmp eq i32 %next, %i\n\
                \x20 br i1 %done, label %x, label %l\nx:\n";
    let module = load_bytes(&emit_vulkan_spirv(&kernel(body)).expect("translate")).expect("load");
    let module = crate::passes::transform(module, Stage::Kernel, None, None, None, Some("k")).expect("interface");
    let spv: Vec<u8> = module.assemble().iter().flat_map(|w| w.to_le_bytes()).collect();
    crate::tools::spirv_val_bytes(&spv, std::path::Path::new("")).expect("the phi's value has a definition");
}

#[test]
fn a_typed_copy_of_a_union_with_a_hole_is_refused() {
    let body = "  %u = alloca [2 x %union.U], align 8\n  %p = getelementptr inbounds [2 x %union.U], ptr %u, i64 0, i64 0\n\
                \x20 %q = getelementptr inbounds [2 x %union.U], ptr %u, i64 0, i64 1\n\
                \x20 call void @llvm.memcpy.p0.p0.i64(ptr %q, ptr %p, i64 16, i1 false)\n";
    let ll = kernel(body) + "declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)\n";
    let error = emit_vulkan_spirv(&ll).expect_err("member by member copy");
    assert!(error.contains("a copy of a union loses"), "{error}");
}

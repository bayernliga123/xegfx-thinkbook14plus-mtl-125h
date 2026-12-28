use crate::native::without_padding_copies;

/// Two records with padding at bytes 6, 7 and 21 to 23; `%i` and `%j` are run-time numbers.
fn kernel(space: u32, field: &str, body: &str) -> String {
    let (globals, locals, ptr) = match space {
        0 => ("", "  %x = alloca [7 x %K], align 4\n  %y = alloca [7 x %K], align 4\n", "ptr"),
        _ => ("@x = internal addrspace(3) global [7 x %K] undef, align 4\n@y = internal addrspace(3) global [7 x %K] undef, align 4\n",
            "", "ptr addrspace(3)"),
    };
    let sigil = if space == 0 { "%" } else { "@" };
    let body = body.replace("PTR", ptr).replace("$", sigil);
    format!(r#"%union.U = type {{ {{ <3 x i8>, i16 }} }}
%K = type {{ {field}, [3 x i32], i8 }}
{globals}declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @llvm.memcpy.p0.p3.i64(ptr, ptr addrspace(3), i64, i1)
declare void @llvm.memcpy.p3.p0.i64(ptr addrspace(3), ptr, i64, i1)
define void @k(ptr addrspace(1) %o) {{
entry:
{locals}  %t = alloca [3 x i8], align 1
  %n = load i32, ptr addrspace(1) %o, align 4
  %i = zext i32 %n to i64
  %first = getelementptr inbounds [7 x %K], {ptr} {sigil}x, i64 0, i64 %i, i32 LAST
  store i8 9, {ptr} %first, align 4
{body}
  %last = getelementptr inbounds [7 x %K], {ptr} {sigil}y, i64 0, i64 %i, i32 LAST
  %b = load i8, {ptr} %last, align 4
  %r = zext i8 %b to i32
  store i32 %r, ptr addrspace(1) %o, align 4
  ret void
}}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
"#).replace("LAST", if field == RECORD { "3" } else { "2" }).replace("MID", if field == RECORD { "2" } else { "1" })
}

const RECORD: &str = "<3 x i8>, i16";

/// `y[i] = x[i]` as the compiler splits it: the tail through a byte array, bytes 6 and 7 through a phi.
const SPLIT: &str = r#"  %a6 = getelementptr inbounds [7 x %K], PTR $x, i64 0, i64 %i, i32 0, i64 6
  %c6 = bitcast PTR %a6 to PTR
  %v6 = load i16, PTR %c6, align 2
  %a21 = getelementptr inbounds [7 x %K], PTR $x, i64 0, i64 %i, i32 0, i64 21
  call void @llvm.memcpy.p0.pS.i64(ptr align 1 %t, PTR align 1 %a21, i64 3, i1 false)
  %al = getelementptr inbounds [7 x %K], PTR $x, i64 0, i64 %i, i32 LAST
  %vl = load i8, PTR %al, align 4
  %am = getelementptr inbounds [7 x %K], PTR $x, i64 0, i64 %i, i32 MID, i64 1
  %vm = load i32, PTR %am, align 4
  %bm = getelementptr inbounds [7 x %K], PTR $y, i64 0, i64 %i, i32 MID, i64 %i
  store i32 %vm, PTR %bm, align 4
  %q = icmp eq i32 %n, 3
  br i1 %q, label %then, label %join
then:
  br label %join
join:
  %w = phi i16 [ %v6, %entry ], [ undef, %then ]
  %b6 = getelementptr inbounds [7 x %K], PTR $y, i64 0, i64 %i, i32 0, i64 6
  %d6 = bitcast PTR %b6 to PTR
  store i16 %w, PTR %d6, align 2
  %b21 = getelementptr inbounds [7 x %K], PTR $y, i64 0, i64 %i, i32 0, i64 21
  call void @llvm.memcpy.pS.p0.i64(PTR align 1 %b21, ptr align 1 %t, i64 3, i1 false)
  %bl = getelementptr inbounds [7 x %K], PTR $y, i64 0, i64 %i, i32 LAST
  store i8 %vl, PTR %bl, align 4"#;

fn split(space: u32, field: &str, more: &str) -> String {
    kernel(space, field, &(SPLIT.replace("pS", &format!("p{space}")) + more))
}

fn translated(ll: &str) -> String {
    let spv = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).unwrap();
    crate::tools::spirv_val_bytes(&spv, std::path::Path::new("")).unwrap();
    crate::disassemble(&spv).unwrap()
}

#[test]
fn a_record_keeps_its_type_when_its_padding_is_copied() {
    for space in [0, 3] {
        let ll = split(space, RECORD, "");
        assert!(crate::native::emit_vulkan_spirv(&ll).unwrap_err().contains(crate::MEMBER_WALK));
        let bare = without_padding_copies(&ll).unwrap();
        for gone in ["i64 6", "i64 21", "call void", "%v6", "store i16"] {
            assert!(!bare.contains(gone), "{gone}: {bare}");
        }
        assert!(bare.contains("store i8 %vl") && bare.contains("store i32 %vm"), "{bare}");
        // 7 * 24 bytes as words or as bytes
        let asm = translated(&ll);
        assert!(!asm.contains(" 42\n") && !asm.contains(" 168\n"), "{asm}");
    }
}

/// A member of a union may keep its data where the member that names the storage has padding.
#[test]
fn padding_inside_a_union_is_data() {
    for space in [0, 3] {
        let ll = split(space, "%union.U", "").replace("i32 0, i64", "i32 0, i32 0, i32 0, i64");
        assert_eq!(without_padding_copies(&ll), None);
    }
}

#[test]
fn padding_that_is_read_or_written_through_a_byte_pointer_stays() {
    let read = "\n  %u = load i8, PTR %b21, align 1\n  %uu = zext i8 %u to i32\n  store i32 %uu, ptr addrspace(1) %o, align 4";
    let walked = "\n  %p = getelementptr inbounds i8, PTR $y, i64 %i\n  %u = load i8, PTR %p, align 1\n  %uu = zext i8 %u to i32\n  store i32 %uu, ptr addrspace(1) %o, align 4";
    let through_member = walked.replace("i8, PTR $y, i64 %i", "[7 x %K], PTR $y, i64 0, i64 0, i32 0, i64 %i");
    let written = "\n  %m = trunc i32 %n to i8\n  store i8 %m, PTR %b21, align 1";
    let temporary = "\n  %u = load i8, ptr %t, align 1\n  %uu = zext i8 %u to i32\n  store i32 %uu, ptr addrspace(1) %o, align 4";
    for space in [0, 3] {
        for more in [read, walked, &through_member, written, temporary] {
            assert_eq!(without_padding_copies(&split(space, RECORD, more)), None, "{more}");
        }
        let ll = split(space, RECORD, read);
        let asm = translated(&ll);
        assert!(asm.contains(" 42\n") || asm.contains(" 168\n"), "{asm}");
    }
}

/// Bytes 5 and 6 are a part of the second member and one byte of padding.
#[test]
fn an_access_that_is_not_all_padding_stays() {
    let ll = split(0, RECORD, "\n  %e = getelementptr inbounds [7 x %K], PTR $y, i64 0, i64 %i, i32 0, i64 5\n  %f = load i16, PTR %e, align 1\n  %g = zext i16 %f to i32\n  store i32 %g, ptr addrspace(1) %o, align 4");
    assert_eq!(without_padding_copies(&ll), None);
}

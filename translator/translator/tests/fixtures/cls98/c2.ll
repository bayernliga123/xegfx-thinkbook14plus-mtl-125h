; Copy 78 56 34 at offset 2. The word at offset 3 is 56 34 00 00.
target triple = "air64-apple-macosx14.0.0"
declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
define void @k(ptr addrspace(1) %out, i32 %i) {
entry:
  %src = alloca i32, align 4
  %a = alloca [8 x i8], align 4
  store i32 305419896, ptr %src, align 4
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 8, i1 false)
  %dst = getelementptr i8, ptr %a, i32 2
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 3, i1 false)
  %q = getelementptr i8, ptr %a, i32 3
  %v = load i32, ptr %q, align 1
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

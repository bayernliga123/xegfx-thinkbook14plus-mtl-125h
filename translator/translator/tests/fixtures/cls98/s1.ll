; Even lanes return 22, odd lanes return 11.
target triple = "air64-apple-macosx14.0.0"
define void @k(ptr addrspace(1) %out, i32 %i) {
entry:
  %a = alloca [2 x i32], align 4
  %p = getelementptr inbounds [2 x i32], ptr %a, i32 0, i32 0
  %q = getelementptr inbounds i32, ptr %p, i32 1
  store i32 11, ptr %p, align 4
  store i32 22, ptr %q, align 4
  %odd = trunc i32 %i to i1
  %s = select i1 %odd, ptr %p, ptr %q
  %v = load i32, ptr %s, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

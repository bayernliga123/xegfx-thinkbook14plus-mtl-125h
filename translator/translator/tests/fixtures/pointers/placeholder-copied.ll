define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %s = alloca [4 x i32], align 4
  %t1 = and i32 %i, 1
  %c = icmp ne i32 %t1, 0
  %p0 = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 0
  store i32 11, ptr %p0, align 4
  %p1 = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 1
  store i32 12, ptr %p1, align 4
  %q0 = inttoptr i64 123 to ptr addrspace(2)
  %sl = alloca ptr addrspace(2), align 8
  store ptr addrspace(2) %q0, ptr %sl, align 8
  %q1 = load ptr addrspace(2), ptr %sl, align 8
  %q2 = freeze ptr addrspace(2) %q1
  %q = getelementptr i8, ptr addrspace(2) %q2, i64 1
  %v = load i8, ptr addrspace(2) %q, align 1
  store i8 %v, ptr addrspace(1) %out, align 1
  ret void
}

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11, !12, !13}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"a"}
!11 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"b"}
!12 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!13 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

declare ptr addrspace(1) @air.get_null_intersection_function_table()
define internal void @w(ptr addrspace(1) %q) {
  %ok = icmp ne ptr addrspace(1) %q, null
  br i1 %ok, label %then, label %exit
then:
  store i32 9, ptr addrspace(1) %q, align 4
  br label %exit
exit:
  ret void
}
define void @k(ptr addrspace(1) %out, i32 %i) {
  %p = call ptr addrspace(1) @air.get_null_intersection_function_table()
  call void @w(ptr addrspace(1) %p)
  store i32 3, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!11 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

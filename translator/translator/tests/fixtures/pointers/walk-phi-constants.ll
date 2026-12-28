@g1 = internal addrspace(3) global [16 x i32] undef, align 8
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %t1 = and i32 %i, 1
  %c2 = icmp ne i32 %t1, 0
  %t10 = zext i32 %t1 to i64
  %p107 = getelementptr inbounds [16 x i32], ptr addrspace(3) @g1, i64 0, i64 10
  %p108 = getelementptr inbounds [16 x i32], ptr addrspace(3) @g1, i64 0, i64 1
  br i1 %c2, label %L114, label %L115
L114:
  br label %L116
L115:
  br label %L116
L116:
  %q117 = phi ptr addrspace(3) [ %p108, %L114 ], [ %p107, %L115 ]
  %p109 = getelementptr inbounds [16 x i32], ptr addrspace(3) @g1, i64 0, i64 6
  %p110 = getelementptr inbounds i32, ptr addrspace(3) %p109, i64 %t10
  %t120 = ptrtoint ptr addrspace(3) %p110 to i64
  %t121 = ptrtoint ptr addrspace(3) %q117 to i64
  %t122 = sub i64 %t120, %t121
  %t123 = trunc i64 %t122 to i32
  %c129 = icmp uge ptr addrspace(3) %p110, %q117
  %q130 = select i1 %c129, ptr addrspace(3) %p110, ptr addrspace(3) %q117
  %v = load i32, ptr addrspace(3) %q130, align 4
  %s = add i32 %v, %t123
  store i32 %s, ptr addrspace(1) %out, align 4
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

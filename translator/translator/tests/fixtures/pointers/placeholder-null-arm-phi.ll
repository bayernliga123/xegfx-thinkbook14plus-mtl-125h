define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %s = alloca [4 x i32], align 4
  %t1 = and i32 %i, 1
  %c = icmp ne i32 %t1, 0
  %t2 = and i32 %i, 2
  %d = icmp ne i32 %t2, 0
  %p0 = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 0
  store i32 11, ptr %p0, align 4
  %p1 = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 1
  store i32 12, ptr %p1, align 4
  %z = zext i32 %t1 to i64
  %pd = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 %z
  br i1 %c, label %x, label %y
x:
  br label %m
y:
  br label %m
m:
  %ph = phi ptr [ %p0, %x ], [ %p1, %y ]
  %q1 = select i1 %d, ptr %ph, ptr null
  br i1 %c, label %u, label %v
u:
  br label %n2
v:
  br label %n2
n2:
  %q = phi ptr [ %q1, %u ], [ %ph, %v ]
  %n = icmp ne ptr %q, null
  %r = zext i1 %n to i32
  store i32 %r, ptr addrspace(1) %out, align 4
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

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %h = alloca [2 x ptr addrspace(1)]
  %s0 = getelementptr inbounds [2 x ptr addrspace(1)], ptr %h, i64 0, i64 0
  store ptr addrspace(1) %a, ptr %s0
  %s1 = getelementptr inbounds [2 x ptr addrspace(1)], ptr %h, i64 0, i64 1
  store ptr addrspace(1) %b, ptr %s1
  %v6 = load ptr addrspace(1), ptr %s1
  %c = icmp eq i32 %i, 1
  %v10 = select i1 %c, ptr addrspace(1) %a, ptr addrspace(1) %v6
  %d = icmp ugt i32 %i, 2
  br i1 %d, label %T, label %F
T:
  %q1 = getelementptr inbounds i32, ptr addrspace(1) %v10, i64 1
  br label %M
F:
  %q2 = getelementptr inbounds i32, ptr addrspace(1) %v10, i64 2
  br label %M
M:
  %q = phi ptr addrspace(1) [ %q1, %T ], [ %q2, %F ]
  %x = load i32, ptr addrspace(1) %q
  store i32 %x, ptr addrspace(1) %out
  ret void
}

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11, !12, !90}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"a"}
!11 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"b"}
!12 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!90 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

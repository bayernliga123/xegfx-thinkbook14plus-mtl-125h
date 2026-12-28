; 3-way phi of constant offsets into two raw buffers skips 2-arm pattern and collapses to Private zero pointer
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"


define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %m = and i32 %i, 3
  %c0 = icmp eq i32 %m, 0
  %c1 = icmp eq i32 %m, 1
  %aw = load i32, ptr addrspace(1) %a, align 4
  %bw = load i32, ptr addrspace(1) %b, align 4
  br i1 %c0, label %L0, label %mid
mid:
  br i1 %c1, label %L1, label %L2
L0:
  %pa0 = getelementptr i8, ptr addrspace(1) %a, i64 16
  br label %merge
L1:
  %pa1 = getelementptr i8, ptr addrspace(1) %a, i64 24
  br label %merge
L2:
  %pb0 = getelementptr i8, ptr addrspace(1) %b, i64 8
  br label %merge
merge:
  %p = phi ptr addrspace(1) [ %pa0, %L0 ], [ %pa1, %L1 ], [ %pb0, %L2 ]
  %v = load i8, ptr addrspace(1) %p, align 1
  %vz = zext i8 %v to i32
  %o0 = getelementptr i32, ptr addrspace(1) %out, i64 0
  store i32 %vz, ptr addrspace(1) %o0, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %out, i64 1
  store i32 %aw, ptr addrspace(1) %o1, align 4
  %o2 = getelementptr i32, ptr addrspace(1) %out, i64 2
  store i32 %bw, ptr addrspace(1) %o2, align 4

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
!12 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 64, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!90 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

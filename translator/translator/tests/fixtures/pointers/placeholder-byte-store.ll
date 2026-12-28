; a helper stores through a byte gep into a private array: the store was lost
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
define internal void @h(ptr %p) {
  store i32 1234567, ptr %p, align 4
  ret void
}
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %s = alloca [4 x i32], align 8
  %t1 = and i32 %i, 1
  %c2 = icmp ne i32 %t1, 0
  %p3 = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 0
  store i32 0, ptr %p3, align 4
  %p4 = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 1
  store i32 0, ptr %p4, align 4
  %p5 = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 2
  store i32 0, ptr %p5, align 4
  %p6 = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 3
  store i32 0, ptr %p6, align 4
  %p7 = getelementptr inbounds i8, ptr %s, i64 8
  call void @h(ptr %p7)
  %p8 = getelementptr inbounds [4 x i32], ptr %s, i64 0, i64 2
  %v9 = load i32, ptr %p8, align 4
  %t10 = mul i32 0, 31
  %s11 = add i32 %t10, %v9
  store i32 %s11, ptr addrspace(1) %out, align 4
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

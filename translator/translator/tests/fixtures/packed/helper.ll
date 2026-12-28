target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

%P = type <{ i8, i32, i16 }>
@g52 = internal addrspace(3) global [8 x %P] undef, align 1
define internal i32 @h52(ptr addrspace(3) %p) {
entry:
  %v = load i32, ptr addrspace(3) %p, align 1
  ret i32 %v
}
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %out, i32 %i) {
entry:
  %m = and i32 %i, 7
  %idx = zext i32 %m to i64
  %e = getelementptr [8 x %P], ptr addrspace(3) @g52, i64 0, i64 %idx
  %s0 = getelementptr %P, ptr addrspace(3) %e, i64 0, i32 0
  %s1 = getelementptr %P, ptr addrspace(3) %e, i64 0, i32 1
  %s2 = getelementptr %P, ptr addrspace(3) %e, i64 0, i32 2
  %b = trunc i32 %i to i8
  %h = trunc i32 %i to i16
  %x = add i32 %i, 305419896
  store i8 %b, ptr addrspace(3) %s0, align 1
  store i32 %x, ptr addrspace(3) %s1, align 1
  store i16 %h, ptr addrspace(3) %s2, align 1
  %p = getelementptr %P, ptr addrspace(3) %e, i64 0, i32 1
  %v = call i32 @h52(ptr addrspace(3) %p)
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11, !90}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"a"}
!11 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!90 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

; a coherent store through an unmodelled pointer was dropped
declare void @air.store.device_coherent.i32.p1i32(i32, ptr addrspace(1))
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
%P = type { i32, i32 }
define internal ptr addrspace(1) @h(ptr addrspace(1) %x, ptr addrspace(1) %y, i1 %c) {
  br i1 %c, label %t, label %f
t:
  %mx = getelementptr inbounds %P, ptr addrspace(1) %x, i64 0, i32 1
  ret ptr addrspace(1) %mx
f:
  %my = getelementptr inbounds %P, ptr addrspace(1) %y, i64 0, i32 1
  ret ptr addrspace(1) %my
}
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %t1 = and i32 %i, 1
  %c2 = icmp ne i32 %t1, 0
  %e3 = getelementptr inbounds %P, ptr addrspace(1) %b, i64 0
  %e4 = getelementptr inbounds %P, ptr addrspace(1) %b, i64 0
  %q5 = call ptr addrspace(1) @h(ptr addrspace(1) %e3, ptr addrspace(1) %e4, i1 %c2)
  call void @air.store.device_coherent.i32.p1i32(i32 5, ptr addrspace(1) %q5)
  store i32 1, ptr addrspace(1) %out, align 4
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

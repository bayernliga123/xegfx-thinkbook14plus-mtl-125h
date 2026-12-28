; a helper swaps two slots: the store through the reloaded pointer was lost
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
%PK = type <{ i8, i32, i32, i16 }>
define internal void @h0(ptr %x, ptr %y) {
  %v = load ptr addrspace(1), ptr %x, align 8
  %w = load ptr addrspace(1), ptr %y, align 8
  store ptr addrspace(1) %w, ptr %x, align 8
  store ptr addrspace(1) %v, ptr %y, align 8
  ret void
}
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %st = alloca { i32, ptr addrspace(1), ptr addrspace(1) }, align 8
  %sl0 = getelementptr inbounds { i32, ptr addrspace(1), ptr addrspace(1) }, ptr %st, i64 0, i32 1
  %sl1 = getelementptr inbounds { i32, ptr addrspace(1), ptr addrspace(1) }, ptr %st, i64 0, i32 2
  %p17 = getelementptr inbounds %PK, ptr addrspace(1) %b, i64 3, i32 2
  store ptr addrspace(1) %p17, ptr %sl0, align 8
  store ptr addrspace(1) %b, ptr %sl1, align 8
  call void @h0(ptr %sl1, ptr %sl0)
  %lp26 = load ptr addrspace(1), ptr %sl1, align 8
  store i32 0, ptr addrspace(1) %lp26, align 1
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

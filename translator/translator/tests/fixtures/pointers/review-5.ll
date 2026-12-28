target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"
%struct.V = type { i32, i32 }
define void @k(ptr addrspace(1) "air-buffer-no-alias" %o, i32 %i) {
entry:
  %v = alloca [2 x %struct.V], align 4
  %p0 = getelementptr inbounds [2 x %struct.V], ptr %v, i64 0, i64 0
  %p1 = getelementptr inbounds [2 x %struct.V], ptr %v, i64 0, i64 0, i32 0
  %cmp = icmp eq ptr %p0, %p1
  %r = zext i1 %cmp to i32
  %idx = zext i32 %i to i64
  %dst = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idx
  store i32 %r, ptr addrspace(1) %dst, align 4
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
